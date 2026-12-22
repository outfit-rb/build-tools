# frozen_string_literal: true

require "openssl"
require_relative "test_helper"
require_relative "support/shell_recorder"
require_relative "../tasks/ruby_spec"

# The APK the Android ruby's ruby/spec runs in, and the emulator it runs
# on, asserted on the files the check writes and the commands that would
# build, boot, install, and drive them: a recorder takes the place of the
# SDK's tools, so no emulator starts, and the test runs on every system.
class RubySpecEmulatorTest < Minitest::Test
  PINS = {
    "api" => 37,
    "platform" => { "url" => "https://dl.google.com/platform-37.0_r02.zip", "sha256" => "2" },
    "hosts" => {
"x86_64-linux" => {
      "emulator" => { "url" => "https://dl.google.com/emulator.zip", "sha256" => "3" },
      "platform-tools" => { "url" => "https://dl.google.com/platform-tools.zip", "sha256" => "4" },
      "build-tools" => { "url" => "https://dl.google.com/build-tools.zip", "sha256" => "5" },
      "jre" => { "url" => "https://example.com/jre.tar.gz", "sha256" => "6" },
    },
},
  }.freeze

  # The images inputs/phones.yml pins, oldest first.
  IMAGES = [
    { "api" => 34, "url" => "https://dl.google.com/x86_64-34_r04.zip", "sha256" => "7" },
    { "api" => 37, "url" => "https://dl.google.com/x86_64-37.0_r06.zip", "sha256" => "1" },
  ].freeze

  # Stands in for the Android ruby's RubyBuilder: its host, its
  # downloads, and its recipe's NDK.
  class Builder
    Recipe = Struct.new(:targets) do
      def compiler(target)
        targets << target
        "/ndk/x86_64-linux-android34-clang"
      end
    end

    attr_reader :build_dir, :recipe

    def initialize(build_dir)
      @build_dir = build_dir
      @recipe = Recipe.new([])
    end

    def host = Outfit::Platform.find("x86_64-linux")
    def fetch(url, sha256) = "/downloads/#{sha256}/#{File.basename(url)}"
  end

  LINKS = "arm64-v8a\tlibruby.so\tlib/libruby.so\n" \
    "x86_64\tlibruby.so\tlib/libruby.so\n" \
    "x86_64\tliboutfittedrubyext.4.1.0+8.x86_64-linux-android.openssl.so\tlib/ruby/4.0.0+8/x86_64-linux-android/openssl.so\n"

  def setup
    @root = Dir.mktmpdir
    @work = File.join(@root, "work")
    @ruby = File.join(@root, "ruby")
    {
      "lib/ruby/4.0.0+8/rubygems.rb" => "",
      "include/ruby-4.0.0+8/ruby.h" => "",
      "libexec/cert.pem" => "",
      "outfit.links" => LINKS,
      "OutfittedRuby.aar" => "",
    }.each { |path, text| write(File.join(@ruby, path), text) }
    @specs = File.join(@root, "specs")
    write(File.join(@specs, "ruby", "optional", "capi", "ext", "array_spec.c"), "")
    write(File.join(@specs, "mspec", "bin", "mspec-run"), "")
    @builder = Builder.new(File.join(@root, "build"))
    @port = RubySpec::Phone::Emulator.free_port
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def write(path, text)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end

  # What the tools leave: unzip a folder for each tool, and the AAR's
  # libraries; the compiler what it was told to write.
  def unzip(command)
    into = command[command.index("-d") + 1]
    if command.include?("jni/x86_64/*")
      write(File.join(into, "jni", "x86_64", "libruby.so"), "")
    else
      FileUtils.mkdir_p(File.join(into, "tool"))
    end
  end

  def shell(status: "0\n", running: "running\n", crash: "F libc : fdsan\n", **)
    ShellRecorder.new({
      %w[unzip] => -> (command) { unzip(command) },
      %w[/ndk/x86_64-linux-android34-clang] => -> (command) { write(command.last, "") },
      [adb, "-s"] => "",
      [adb, "-s", serial, "shell", "getprop sys.boot_completed"] => "1\n",
      [adb, "-s", serial, "shell", "pm path #{package}"] => "package:/data/app/~~a==/#{package}-b==/base.apk\n",
      [adb, "-s", serial, "shell", "run-as #{package} cat #{files}/status"] => status,
      [adb, "-s", serial, "shell", "pidof #{package} || true"] => "123\n",
      [adb, "-s", serial, "shell", "test -d /proc/123 && echo running || true"] => running,
      [adb, "-s", serial, "logcat", "-d", "-b", "crash"] => crash,
    }, **)
  end

  def package = RubySpec::Phone::Emulator::PACKAGE
  def files = "/data/user/0/#{package}/files"
  def adb = File.join(@work, "sdk", "platform-tools", "adb")
  def serial = "emulator-#{@port}"

  def emulator(shell, clock: -> { 0 }, image: IMAGES.last)
    RubySpec::Phone::Emulator.new(shell:, builder: @builder, work: @work, pins: PINS, image:, clock:, sleeper: -> (_) {})
  end

  def opened(shell = self.shell, image: IMAGES.last)
    device = emulator(shell, image:)
    device.open(@ruby, @specs, version: "4.0.0")
    device
  end

  def test_each_tool_comes_from_its_pinned_download_where_the_sdk_keeps_it
    shell = self.shell
    opened(shell)

    sdk = File.join(@work, "sdk")
    assert shell.ran?("unzip", "-q", "-o", "/downloads/3/emulator.zip", "-d", sdk)
    assert shell.ran?("unzip", "-q", "-o", "/downloads/4/platform-tools.zip", "-d", sdk)
    assert shell.ran?("unzip", "-q", "-o", "/downloads/1/x86_64-37.0_r06.zip", "-d", File.join(sdk, "system-images", "android-37", "default", "x86_64", ".."))
    assert shell.ran?("tar", "-xzf", "/downloads/6/jre.tar.gz", "-C", File.join(@work, "jre"), "--strip-components=1")
  end

  # The app's library is app.c, compiled with the NDK's compiler for the
  # ABI the emulator runs, against libruby.so and the x86_64 headers,
  # aligned for 16 KB pages as the ruby's own libraries are.
  def test_the_apk_holds_the_apps_library_beside_the_aars_and_is_aligned_and_signed
    shell = self.shell
    opened(shell)

    apk = File.join(@work, "apk")
    compile = shell.commands.find { |command| command.last == File.join(apk, "lib", "x86_64", "librubyspecapp.so") }
    assert_includes compile, "-I#{File.join(@ruby, 'include', 'ruby-4.0.0+8', 'x86_64-linux-android')}"
    assert_includes compile, "-Wl,-z,max-page-size=16384"
    assert_equal ["x86_64"], @builder.recipe.targets.map(&:abi).uniq
    assert File.directory?(@builder.build_dir)
    assert_includes File.read(File.join(apk, "AndroidManifest.xml")), "android.permission.INTERNET"
    python = shell.commands.find { |command| command.first == "python3" }
    assert_equal ["lib/x86_64/libruby.so", "lib/x86_64/librubyspecapp.so"], python.last(2)
    assert shell.ran?(File.join(@work, "build-tools", "tool", "zipalign"), "-P", "16", "-f", "4")
    assert shell.ran?(File.join(@work, "jre", "bin", "java"), "-jar", File.join(@work, "build-tools", "tool", "lib", "apksigner.jar"), "sign")
    assert shell.ran?(adb, "-s", serial, "install", "-r", "-t", File.join(apk, "#{package}.apk"))
  end

  # The image of the oldest Android the ruby runs on boots the same app,
  # built for the newest API level the platform pins.
  def test_an_emulator_of_the_oldest_image_boots_that_image_and_runs_the_same_app
    shell = self.shell
    device = opened(shell, image: IMAGES.first)

    sdk = File.join(@work, "sdk")
    assert_equal "android API 34", device.name
    assert shell.ran?("unzip", "-q", "-o", "/downloads/7/x86_64-34_r04.zip", "-d", File.join(sdk, "system-images", "android-34", "default", "x86_64", ".."))
    refute shell.ran?("unzip", "-q", "-o", "/downloads/1/x86_64-37.0_r06.zip", "-d", File.join(sdk, "system-images", "android-37", "default", "x86_64", ".."))
    assert_includes File.read(File.join(@work, "avd", "ruby-spec.avd", "config.ini")), "image.sysdir.1=system-images/android-34/default/x86_64/\n"
    assert_includes File.read(File.join(@work, "avd", "ruby-spec.ini")), "target=android-34\n"
    manifest = File.read(File.join(@work, "apk", "AndroidManifest.xml"))
    assert_includes manifest, 'android:minSdkVersion="34" android:targetSdkVersion="37"'
  end

  def test_the_emulator_boots_an_avd_of_the_pinned_image_on_ports_of_its_own
    shell = self.shell
    device = opened(shell)

    assert_equal "android API 37", device.name

    config = File.read(File.join(@work, "avd", "ruby-spec.avd", "config.ini"))
    assert_includes config, "image.sysdir.1=system-images/android-37/default/x86_64/\n"
    start = shell.commands.find { |command| command.first.end_with?("emulator/emulator") }
    assert_equal ["-avd", "ruby-spec", "-port", @port.to_s], start[1, 4]
    assert_equal (@port + 1000).to_s, shell.environments[shell.commands.index(start)].fetch("ANDROID_ADB_SERVER_PORT")
  end

  def test_an_emulator_that_never_boots_fails
    shell = self.shell
    shell = ShellRecorder.new({
%w[unzip] => -> (command) { unzip(command) },
%w[/ndk/x86_64-linux-android34-clang] => -> (command) { write(command.last, "") },
})
    times = [0, 0, 601]
    device = emulator(shell, clock: -> { times.shift || 601 })

    error = assert_raises(RubySpec::Phone::Shell::Failure) { device.open(@ruby, @specs, version: "4.0.0") }

    assert_match(/didn't boot within 600 seconds/, error.message)
  end

  # The ruby goes into the app's files as an app puts it, with each of
  # the ABI's libraries linked where Ruby looks for it, and the C API
  # specs' extensions compiled for the ABI.
  def test_the_ruby_and_the_specs_go_into_the_apps_files_through_run_as
    shell = self.shell
    opened(shell)

    stage = File.join(@work, "stage")
    assert File.file?(File.join(stage, "ruby", "lib", "ruby", "4.0.0+8", "rubygems.rb"))
    assert File.file?(File.join(stage, "spec", "ruby", "ext", "ruby", "4.0.0", "array_spec.so"))
    libraries = "/data/app/~~a==/#{package}-b==/lib/x86_64"
    assert_equal "set -e\nmkdir -p ruby/lib\nln -sf #{libraries}/libruby.so ruby/lib/libruby.so\n" \
      "mkdir -p ruby/lib/ruby/4.0.0+8/x86_64-linux-android\n" \
      "ln -sf #{libraries}/liboutfittedrubyext.4.1.0+8.x86_64-linux-android.openssl.so ruby/lib/ruby/4.0.0+8/x86_64-linux-android/openssl.so\n" \
      "mkdir -p ruby/bin /data/user/0/#{package}/cache/rs\nln -sf #{libraries}/librubyexe.so ruby/bin/ruby\n" \
      "touch spec/ruby/ext/ruby/4.0.0/array_spec.so\n", File.read(File.join(stage, "links.sh"))
    assert shell.ran?(adb, "-s", serial, "shell", "run-as #{package} sh -c 'mkdir -p #{files} && cd #{files} && tar -xf /data/local/tmp/ruby-spec.tar --no-same-owner && sh links.sh'")
  end

  def test_the_device_names_the_apps_folders_as_the_app_sees_them
    device = emulator(shell)

    assert_equal [files, "#{files}/spec/ruby", "#{files}/ruby/bin/ruby", [], "/data/user/0/#{package}/cache/rs/core"],
      [device.folder, device.specs, device.ruby, device.configuration, device.temporary("core")]
  end

  def test_a_file_written_goes_into_the_apps_files_and_one_read_comes_out
    shell = self.shell
    device = opened(shell)

    device.write("arguments", "-e\n")

    assert_equal "-e\n", File.read(File.join(@work, "launch", "arguments"))
    assert shell.ran?(adb, "-s", serial, "shell", "run-as #{package} sh -c 'cp /data/local/tmp/arguments #{files}/arguments'")
    assert_equal "0\n", device.read("status")
  end

  def test_a_file_the_app_lacks_reads_as_nil
    device = opened(shell(status: :fail))

    assert_nil device.read("status")
  end

  def test_a_launch_starts_the_activity_and_waits_for_the_status
    shell = self.shell
    device = opened(shell)

    assert_equal 0, device.launch(60)
    assert shell.ran?(adb, "-s", serial, "shell", "am start -S -W -n #{package}/android.app.NativeActivity")
    assert shell.ran?(adb, "-s", serial, "logcat", "-b", "crash", "-c")
    refute shell.ran?(adb, "-s", serial, "logcat", "-c")
    assert_equal "The system logged:\nF libc : fdsan\n", device.log
  end

  def test_a_launch_with_no_crash_logged_has_no_log
    device = opened(shell(crash: ""))
    device.launch(60)

    assert_nil device.log
  end

  def test_a_launch_whose_app_ends_without_a_status_returns_at_once
    device = opened(shell(status: :fail, running: "\n"))

    assert_nil device.launch(60)
  end

  # The app can write its status and end between the check's read of the
  # status and its look for the process.
  def test_a_launch_that_ends_as_the_check_looks_for_it_has_its_status
    texts = ["", "", "0\n"]
    device = opened(shell(status: -> (_) { texts.shift }, running: -> (_) { (texts.size > 1) ? "running\n" : "\n" }))

    assert_equal 0, device.launch(60)
  end

  def test_a_launch_that_doesnt_finish_stops_the_app
    shell = self.shell(status: :fail)
    times = ([0] * 10) + ([61] * 10)
    device = emulator(shell, clock: -> { times.shift })
    device.open(@ruby, @specs, version: "4.0.0")

    assert_nil device.launch(60)
    assert shell.ran?(adb, "-s", serial, "shell", "am force-stop #{package}")
  end

  def test_closing_stops_the_emulator_and_the_adb_server
    shell = self.shell
    opened(shell).close

    assert shell.ran?(adb, "-s", serial, "emu", "kill")
    assert shell.ran?(:finish, 7, 60)
    assert shell.ran?(adb, "kill-server")
  end

  def test_closing_an_emulator_never_started_does_nothing
    shell = self.shell
    emulator(shell).close

    assert_empty shell.commands
  end

  def test_the_first_free_pair_of_ports_is_the_emulators
    taken = [5554, 5557]

    assert_equal 5558, RubySpec::Phone::Emulator.free_port(bind: -> (port) { raise Errno::EADDRINUSE if taken.include?(port) })
  end

  def test_no_free_ports_fails
    assert_raises(RubySpec::Phone::Shell::Failure) { RubySpec::Phone::Emulator.free_port(bind: -> (_) { raise Errno::EADDRINUSE }) }
  end

  def test_the_signer_is_a_key_and_its_certificate
    Dir.mktmpdir do |folder|
      key, certificate = RubySpec::Phone::Emulator.signer(folder)

      assert OpenSSL::X509::Certificate.new(File.binread(certificate)).verify(OpenSSL::PKey.read(File.binread(key)))
    end
  end
end
