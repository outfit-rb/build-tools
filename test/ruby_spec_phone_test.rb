# frozen_string_literal: true

require "open3"
require "stringio"
require_relative "test_helper"
require_relative "support/ios_slices"
require_relative "support/without_gmp"
require_relative "support/ruby_source_tarball"
require_relative "../tasks/ruby_spec"

# Running ruby/spec in the app on a phone, one launch for each
# directory, against a device that keeps the app's files in memory and
# answers each launch from a script, so no simulator or emulator starts.
class RubySpecPhoneTest < Minitest::Test
  include WithoutGmp

  # Stands in for a Simulator or an Emulator.
  class Device
    attr_reader :files, :launches

    attr_reader :log, :opened, :closed, :name

    def initialize(results: {}, statuses: {}, output: "", log: nil, name: "ios", hashes: ["String:1 Symbol:2\n", "String:3 Symbol:4\n"])
      @name = name
      @results = results
      @statuses = statuses
      @output = output
      @log = log
      @hashes = hashes.dup
      @files = {}
      @launches = []
    end

    def folder = "/app/files"
    def specs = "/app/files/spec/ruby"
    def ruby = "/app/ruby/bin/ruby"
    def configuration = ["/app/files/ios.mspec"]
    def temporary(directory) = "/tmp/rs/#{directory}"

    def write(name, text)
      @files[name] = text
    end

    def read(name)
      return @printed || @output if name == "output.txt"

      @files[name]
    end

    def open(ruby, specs, version:)
      @opened = [ruby, specs, version]
    end

    def close
      @closed = true
    end

    def launch(seconds)
      words = @files.fetch("arguments").lines(chomp: true)
      return ca_order(words, seconds) if words.first == "/app/files/ca-order.rb"
      return integers(words) if words.first == "/app/files/integers.rb"
      return hashes if words.first == "/app/files/hashes.rb"
      return extension_loaded(words) if words.first == "/app/files/extension.rb"
      return methods_listed if words.first == "/app/files/list_methods.rb"

      directory = words[words.index("-o") + 2]
      @printed = nil
      @launches << [directory, seconds, @files.fetch("arguments"), @files.fetch("environment")]
      @files["#{directory}.yml"] = @results[directory] if @results.key?(directory)
      @statuses.fetch(directory, 0)
    end

    def extension = "/app/program/app_extension.bundle"

    private def extension_loaded(words)
      @launches << [:extension, words[1]]
      @statuses.fetch("extension", 0)
    end

    private def hashes
      @launches << [:hashes]
      @printed = @hashes.shift
      0
    end

    private def methods_listed
      @launches << [:methods]
      @printed = "warning: callcc is obsolete\n+ File.open\n- Dir.home\n"
      0
    end

    private def integers(words)
      @launches << [:integers, words[1]]
      @statuses.fetch("integers", 0)
    end

    private def ca_order(words, seconds)
      @launches << [:ca_order, words[1], seconds, @files.fetch("environment")]
      @statuses.fetch("ca-order", 0)
    end
  end

  NOTHING_FAILED = "---\nexceptions:\ntime: 1.5\nfiles: 13\nexamples: 34\nexpectations: 35\nfailures: 0\nerrors: 0\ntagged: 0\nstarted:\n- \"Array#at reads\"\n"

  def test_the_app_runs_mspec_on_one_directory_as_a_desktop_does_with_the_configuration_of_the_device_and_of_every_phone
    arguments = RubySpec::Phone.arguments("core", "/app/files/core.yml", ["/app/files/ios.mspec"])

    assert_equal [
      "../mspec/bin/mspec-run",
      "-B",
      "default.mspec",
      "-f",
      "yaml",
      "-o",
      "/app/files/core.yml",
      "core",
      "-B",
      "/app/files/ios.mspec",
      "-B",
      "../results.mspec",
      "--timeout",
      "300",
], arguments
  end

  def test_each_launch_gets_its_arguments_and_environment_and_hands_back_mspecs_results
    device = Device.new(results: { "security" => NOTHING_FAILED })

    result = RubySpec::Phone.run_directory(device, "security")

    assert_equal 34, result.examples
    directory, seconds, arguments, environment = device.launches.first
    assert_equal ["security", 1800], [directory, seconds]
    assert_equal "-C\n/app/files/spec/ruby\n../mspec/bin/mspec-run\n-B\ndefault.mspec\n-f\nyaml\n-o\n" \
      "/app/files/security.yml\nsecurity\n-B\n/app/files/ios.mspec\n-B\n../results.mspec\n--timeout\n300\n", arguments
    assert_equal "RUBY_EXE=/app/ruby/bin/ruby\nRUBY_FLAGS=\nSPEC_TEMP_DIR=/tmp/rs/security\n", environment
  end

  # A launch that leaves no results fails with how the app's Ruby ended
  # and the end of what it wrote, which names an example that never
  # ended, or the error that stopped MSpec.
  def test_a_launch_with_no_results_says_how_the_app_ended_and_what_it_wrote
    device = Device.new(statuses: { "core" => 2 }, output: "Example took longer than the configured timeout of 300.0s:\nIO.select waits\n")

    result = RubySpec::Phone.run_directory(device, "core")

    assert_equal ["core: MSpec's run"], result.failed
    assert_equal "MSpec wrote no results for core; the app's Ruby exited with 2, and its output ended:\n" \
      "Example took longer than the configured timeout of 300.0s:\nIO.select waits\n", result.messages.fetch("core: MSpec's run")
  end

  # An app that ended with a signal wrote no status; the system's log
  # of its crash says why.
  def test_a_launch_that_ended_without_a_status_gives_the_systems_log_of_the_crash
    device = Device.new(statuses: { "core" => nil }, log: "The system logged:\nF libc    : fdsan: failed to exchange ownership of file descriptor\n")

    result = RubySpec::Phone.run_directory(device, "core")

    assert_equal "MSpec wrote no results for core; the app ended without an exit status, or didn't finish within 1800 seconds, " \
      "and its output ended:\n(nothing)\nThe system logged:\nF libc    : fdsan: failed to exchange ownership of file descriptor\n",
      result.messages.fetch("core: MSpec's run")
  end

  def test_every_directory_runs_in_a_launch_of_its_own
    device = Device.new(results: RubySpec::DIRECTORIES.to_h { |directory| [directory, NOTHING_FAILED] })

    results = RubySpec::Phone.run(device)

    assert_equal RubySpec::DIRECTORIES, results.map(&:directory)
    assert_equal RubySpec::DIRECTORIES, device.launches.map(&:first)
  end

  # The check unpacks the phone's ruby the build left and ruby/spec from
  # Before ruby/spec, the app runs the script that shows the order its
  # OpenSSL takes CA certificates in, once for each of the order's runs,
  # with the ruby's libexec/cert.pem as its own file: on iOS looking at
  # none of the computer's files, and on Android at those first.
  def test_the_app_shows_the_order_its_openssl_takes_ca_certificates_in
    { "ios" => "bundle", "visionos" => "bundle", "android" => "computer" }.each do |platform, looks|
      device = Device.new(output: "OpenSSL trusts /app/ruby/libexec/cert.pem\n", name: platform)
      out = StringIO.new

      RubySpec::Phone.check_ca_order(platform, device, out:)

      assert_equal RubyBuilder::CaOrder::SCRIPT, device.files.fetch("ca-order.rb")
      assert_equal [
        [:ca_order, "default", 300, ""],
        [:ca_order, "file", 300, "SSL_CERT_FILE=/app/files/ca-order/named.pem\n"],
        [:ca_order, "folder", 300, "SSL_CERT_DIR=/app/files/ca-order/certs\n"],
      ], device.launches
      assert_equal ["folder", "/app/ruby/libexec/cert.pem", looks, "/app/files/ca-order"], device.files.fetch("arguments").lines(chomp: true)[1, 4]
      assert_equal "#{platform}: OpenSSL trusts /app/ruby/libexec/cert.pem\n" * 3, out.string
    end
  end

  def test_an_app_whose_openssl_takes_ca_certificates_out_of_order_fails_the_check
    device = Device.new(statuses: { "ca-order" => 1 }, output: "OpenSSL trusts /CN=Apple, of the computer's files\n")

    error = assert_raises(RubySpec::Error) { RubySpec::Phone.check_ca_order("ios", device, out: StringIO.new) }

    assert_equal "ios's OpenSSL takes its CA certificates out of order: the app's Ruby exited with 1, and its output ended:\n" \
      "OpenSSL trusts /CN=Apple, of the computer's files\n", error.message
    assert_equal 1, device.launches.size

    ended = Device.new(statuses: { "ca-order" => nil }, name: "android API 34")
    error = assert_raises(RubySpec::Error) { RubySpec::Phone.check_ca_order("android", ended, out: StringIO.new) }
    assert_includes error.message, "android API 34's OpenSSL takes its CA certificates out of order: the app ended without an exit status"
  end

  def test_a_script_whose_launch_never_started_the_app_says_what_the_device_found
    device = Device.new(statuses: { "ca-order" => nil }, log: "the Simulator never started the app in 3 launches")

    error = assert_raises(RubySpec::Error) { RubySpec::Phone.check_ca_order("ios", device, out: StringIO.new) }

    assert_includes error.message, "didn't finish within 300 seconds, and its output ended:\n(nothing)\nthe Simulator never started the app in 3 launches"
  end

  # The app names the version of GMP its ruby should use, or none, and
  # one whose Ruby answers otherwise, or gets large arithmetic wrong,
  # fails the check with what it said.
  def test_the_check_has_the_apps_ruby_name_its_gmp_and_do_large_arithmetic
    sources = { "gmp" => { "version" => "1.2.3" } }
    out = StringIO.new
    default, opt_in = Array.new(2) { Device.new(output: "arithmetic is right\n") }

    RubySpec::Phone.check_integers("ios", default, sources, opt_in: false, out:)
    RubySpec::Phone.check_integers("ios", opt_in, sources, opt_in: true, out:)

    assert_equal [[:integers, "none"]], default.launches
    assert_equal [[:integers, "GMP 1.2.3"]], opt_in.launches
    assert_equal RubySpec::Phone::INTEGERS_SCRIPT, opt_in.files.fetch("integers.rb")
    assert_equal "ios: arithmetic is right\n" * 2, out.string

    wrong = Device.new(statuses: { "integers" => 1 }, output: "Integer::GMP_VERSION is none, not GMP 1.2.3\n", name: "android API 34")
    error = assert_raises(RubySpec::Error) { RubySpec::Phone.check_integers("android", wrong, sources, opt_in: true, out:) }
    assert_equal "android API 34's Ruby fails the check of its Integers: the app's Ruby exited with 1, and its output ended:\n" \
      "Integer::GMP_VERSION is none, not GMP 1.2.3\n", error.message
  end

  # ruby/spec's examples that each process has hashes of its own start a
  # second Ruby, which no app on an iPhone can do, so the check launches
  # the app twice instead.
  def test_an_ios_app_has_other_hashes_at_each_launch
    device = Device.new
    out = StringIO.new

    RubySpec::Phone.check_hashes(device, out:)

    assert_equal [[:hashes]] * 2, device.launches
    assert_equal RubySpec::Phone::HASHES_SCRIPT, device.files.fetch("hashes.rb")
    assert_equal "ios: 2 objects have other hashes in a second launch\n", out.string
  end

  # An app on Android can start a second Ruby, so ruby/spec's own
  # examples run there.
  def test_the_android_check_leaves_the_hashes_to_ruby_spec
    device = Device.new(results: RubySpec::DIRECTORIES.to_h { |directory| [directory, NOTHING_FAILED] }, name: "android API 34")

    run, = check("android", device)

    assert_equal RubySpec::DIRECTORIES, run.results.map(&:directory)
    refute_includes device.launches, [:hashes]
    refute_includes device.launches.map(&:first), :extension
  end

  def test_a_hash_that_two_launches_share_fails_the_check
    device = Device.new(hashes: ["String:1 Symbol:2\n", "String:3 Symbol:2\n"])

    error = assert_raises(RubySpec::Error) { RubySpec::Phone.check_hashes(device, out: StringIO.new) }

    assert_equal "ios's Ruby gives the same hash in two launches: Symbol:2", error.message
  end

  # An app holds a gem's C extension in a framework, and the check loads
  # one from there and calls it.
  def test_an_ios_app_calls_a_gems_extension
    out = StringIO.new
    device = Device.new(output: "a gem's extension loads\n")

    RubySpec::Phone.check_extension(device, out:)

    assert_equal [[:extension, "/app/program/app_extension.bundle"]], device.launches
    assert_equal RubySpec::Phone::EXTENSION_SCRIPT, device.files.fetch("extension.rb")
    assert_equal "ios: a gem's extension loads\n", out.string

    broken = Device.new(statuses: { "extension" => 1 }, output: "cannot load such file\n")
    error = assert_raises(RubySpec::Error) { RubySpec::Phone.check_extension(broken, out:) }
    assert_equal "ios's Ruby can't use a gem's C extension: the app's Ruby exited with 1, and its output ended:\ncannot load such file\n", error.message
  end

  # Runs what the app runs with +ruby+, Ruby code, in place of the C
  # extension, whose methods it changes, and returns what it said and
  # whether it passed.
  private def call_extension(ruby = "")
    Dir.mktmpdir do |folder|
      File.write(script = File.join(folder, "extension.rb"), RubySpec::Phone::EXTENSION_SCRIPT)
      File.write(extension = File.join(folder, "app_extension.rb"), <<~RUBY)
        module AppExtension
          def self.wait_for_byte(descriptor) = IO.for_fd(descriptor, autoclose: false).read(1).size
          def self.lock_native_thread = false
          def self.native_thread = 1
          #{ruby}
        end
      RUBY
      text, status = Open3.capture2e(RbConfig.ruby, script, extension)
      [text, status.success?]
    end
  end

  def test_the_script_passes_an_extension_that_waits_without_rubys_lock_and_locks_its_native_thread
    assert_equal ["a gem's extension loads, waits without Ruby's lock, and keeps a Ractor's thread on one native thread\n", true], call_extension
  end

  def test_the_script_fails_an_extension_that_reads_nothing_or_whose_thread_isnt_locked
    assert_equal ["an extension read 0 bytes without Ruby's lock, not 1\n", false],
      call_extension("def self.wait_for_byte(descriptor) = IO.for_fd(descriptor, autoclose: false).read(1).size - 1")
    assert_equal ["a Ractor's thread left the native thread that an extension locked it to\n", false], call_extension("def self.native_thread = rand")
    assert_equal ["a Ractor's thread that an extension locked to a native thread wasn't\n", false], call_extension("def self.lock_native_thread = true")
  end

  # What the app runs prints the hash of each of the ten objects, which
  # differs from one Ruby to the next.
  def test_the_script_prints_ten_hashes_that_differ_between_two_rubies
    first, second = Array.new(2) { IO.popen([RbConfig.ruby, "-e", RubySpec::Phone::HASHES_SCRIPT], &:read).split }

    assert_equal %w[Object Integer Integer Float Rational Complex String Symbol Array Hash], first.map { |each| each[/\A\w+/] }
    assert_empty first & second
  end

  # Ruby's tarball, opens the device on them, and reports as the
  # desktops' check does; the device is closed however the run ends.
  def test_the_check_runs_the_phones_ruby_on_its_device_and_reports
    Dir.mktmpdir do |root|
      sources, downloads = RubySourceTarball.write(root, { "spec/ruby/core/a_spec.rb" => "", "spec/mspec/bin/mspec-run" => "" })
      FileUtils.mkdir_p(File.join(root, "inputs"))
      FileUtils.cp(sources, File.join(root, "inputs", "sources.yml"))
      version = YAML.safe_load_file(sources).dig("ruby", "version")
      FileUtils.mkdir_p(File.join(root, "pack", "ruby-ios"))
      FileUtils.mkdir_p(File.join(root, "tmp", "ruby"))
      Outfit::Archive.pack(File.join(root, "pack", "ruby-ios"), to: File.join(root, "tmp", "ruby", "ruby-#{version}.ios.tar.gz"))
      device = Device.new(results: RubySpec::DIRECTORIES.to_h { |directory| [directory, NOTHING_FAILED] })
      out = StringIO.new

      FileUtils.mv(File.join(root, "pack", "ruby-ios"), File.join(root, "pack", "ruby-ios_optin"))
      Outfit::Archive.pack(File.join(root, "pack", "ruby-ios_optin"), to: File.join(root, "tmp", "ruby", "ruby-#{version}.ios_optin.tar.gz"))
      opt_in = Device.new(results: RubySpec::DIRECTORIES.to_h { |directory| [directory, NOTHING_FAILED] })

      run = RubySpec::Phone.check("ios", device:, root:, work: File.join(root, "work"), downloads: DownloadCache.new(downloads), out:)
      RubySpec::Phone.check("ios", device: opt_in, root:, work: File.join(root, "work-optin"), downloads: DownloadCache.new(downloads), opt_in: true, out: StringIO.new)

      assert_equal ["not implemented on ios, and not listed in tasks/ruby_spec/allowed.yml: Dir.home"], run.faults
      assert_equal ["ios", RubySpec::DIRECTORIES, RubySpec::LISTED.fetch("ios")], [run.name, run.results.map(&:directory), run.listed]
      assert_equal RubySpec::MethodList.new(implemented: %w[File.open], unimplemented: %w[Dir.home]), run.method_list
      assert_equal File.read(RubySpec::LIST_METHODS), device.files.fetch("list_methods.rb")
      assert_equal File.join(root, "work-optin", "ruby", "ruby-ios_optin"), opt_in.opened.first
      ruby, specs, opened_version = device.opened
      assert_equal [File.join(root, "work", "ruby", "ruby-ios"), version[/\A\d+\.\d+\.\d+/]], [ruby, opened_version]
      assert File.file?(File.join(specs, "mspec", "bin", "mspec-run"))
      assert device.closed
      assert_equal [:ca_order, :ca_order, :ca_order, :integers, :hashes, :hashes, :extension, :methods], device.launches.first(8).map(&:first)
      assert_equal "none", device.launches[3].last
      assert_match(/\AGMP \d/, opt_in.launches[3].last)
      assert File.file?(File.join(specs, "results.mspec"))
    end
  end

  # A launch of library that ran to the check's limit, which the device
  # sampled before it ended the app, fails the iOS check as it fails
  # every other directory's, with the example that was starting and the
  # frames the sample found.
  def test_the_ios_check_fails_a_library_launch_that_ran_out_of_time_with_what_it_left
    sampled = "sample found the thread that runs Ruby in, innermost last:\nrb_thread_call_without_gvl\n"
    results = RubySpec::DIRECTORIES.to_h { |directory| [directory, NOTHING_FAILED] }.except("library")
    device = Device.new(results:, statuses: { "library" => nil }, output: "starting: Open3.popen3 reads\n", log: sampled)

    run, = check("ios", device)
    out = StringIO.new
    run.report(record: File::NULL, out:)
    text = out.string

    refute_predicate run, :passed?
    assert_includes text, "::error::failed on ios, and not listed in tasks/ruby_spec/allowed.yml: library: MSpec's run\n" \
      "    MSpec wrote no results for library; the app ended without an exit status, or didn't finish within 1800 seconds, " \
      "and its output ended:\n    starting: Open3.popen3 reads\n"
    assert_includes text, "    rb_thread_call_without_gvl\n"
  end

  # Checks +platform+'s ruby on +device+ with the tarball of a tiny
  # ruby/spec, and returns the Run and what the check said.
  private def check(platform, device)
    Dir.mktmpdir do |root|
      sources, downloads = RubySourceTarball.write(root, { "spec/ruby/core/a_spec.rb" => "", "spec/mspec/bin/mspec-run" => "" })
      FileUtils.mkdir_p(File.join(root, "inputs"))
      FileUtils.cp(sources, File.join(root, "inputs", "sources.yml"))
      version = YAML.safe_load_file(sources).dig("ruby", "version")
      FileUtils.mkdir_p(File.join(root, "pack", "ruby-#{platform}"))
      FileUtils.mkdir_p(File.join(root, "tmp", "ruby"))
      Outfit::Archive.pack(File.join(root, "pack", "ruby-#{platform}"), to: File.join(root, "tmp", "ruby", "ruby-#{version}.#{platform}.tar.gz"))
      out = StringIO.new
      [RubySpec::Phone.check(platform, device:, root:, work: File.join(root, "work"), downloads: DownloadCache.new(downloads), out:), out.string]
    end
  end

  def test_each_phone_has_its_device_as_inputs_phones_yml_pins_it
    root = File.expand_path("..", __dir__)

    ruby = IosSlices.ruby(*IosSlices::IOS)
    simulators = RubySpec::Phone.devices("ios", root:, work: "/w", env: {}, ruby:)
    local = RubySpec::Phone.devices("ios", root:, work: "/w", env: { "OUTFIT_IOS_RUNTIME" => "26.1" }, ruby:)
    emulators = RubySpec::Phone.devices("android", root:, work: "/w")

    pins = YAML.safe_load_file(File.join(root, "inputs", "phones.yml")).fetch("ios")
    assert_equal 1, simulators.size
    simulator = simulators.first
    assert_equal pins.values_at("runtime", "device"), [simulator.instance_variable_get(:@runtime), simulator.instance_variable_get(:@device)]
    assert_equal "26.1", local.first.instance_variable_get(:@runtime)
    assert_equal ["ios"], simulators.map(&:name)
    assert_equal [RubySpec::Phone::Emulator], emulators.map(&:class).uniq
  end

  # A visionOS ruby is judged by visionOS's list, so its device has the
  # platform's name.
  def test_a_visionos_ruby_has_a_vision_pro_alone
    root = File.expand_path("..", __dir__)

    vision, *others = RubySpec::Phone.devices("visionos", root:, work: "/w", env: {})

    assert_empty others
    assert_equal ["visionos", "Apple Vision Pro", "/w/xros-arm64-simulator"], [vision.name, *%i[@device @work].map { |name| vision.instance_variable_get(name) }]
  end

  # An iOS ruby that holds visionOS's slices is checked on a Vision Pro too,
  # after the iPhone, as its slice for the Simulator, in a folder of its
  # own.
  def test_an_ios_ruby_with_slices_for_visionos_has_its_simulator_too
    root = File.expand_path("..", __dir__)
    pins = YAML.safe_load_file(File.join(root, "inputs", "phones.yml")).fetch("visionos")
    devices = -> (env) { RubySpec::Phone.devices("ios", root:, work: "/w", env:, ruby: IosSlices.ruby(*IosSlices::IOS, *IosSlices::VISIONOS)) }
    held = -> (device, *names) { names.map { |name| device.instance_variable_get(name) } }

    phone, vision = devices.call({ "OUTFIT_IOS_RUNTIME" => "26.1" })

    assert_equal ["ios", "ios (visionOS)"], [phone.name, vision.name]
    assert_equal ["26.1", "/w/ios-arm64-simulator"], held.call(phone, :@runtime, :@work)
    assert_equal [*pins.values_at("runtime", "device"), "/w/xros-arm64-simulator"], held.call(vision, :@runtime, :@device, :@work)
    assert_equal "26.2", held.call(devices.call({ "OUTFIT_VISIONOS_RUNTIME" => "26.2" }).last, :@runtime).first
  end

  # Android's ruby is checked on the oldest API level it runs on and on
  # the newest the app is built for, each on an emulator of its own, in a
  # folder of its own.
  def test_android_has_an_emulator_for_the_oldest_api_level_the_ruby_runs_on_and_the_newest_the_app_is_built_for
    root = File.expand_path("..", __dir__)
    pins = YAML.safe_load_file(File.join(root, "inputs", "phones.yml")).fetch("android")

    emulators = RubySpec::Phone.devices("android", root:, work: "/w")

    assert_equal ["android API #{RubyBuilder::Mobile::ANDROID_API}", "android API #{pins.fetch('api')}"], emulators.map(&:name)
    assert_equal %w[/w/api-34 /w/api-37], emulators.map { |each| each.instance_variable_get(:@work) }
  end

  # CI sets it on GitHub's runners, where nobody is at the Mac to
  # answer the Simulator's app's prompts.
  def test_the_simulator_answers_prompts_only_where_ci_is_set
    root = File.expand_path("..", __dir__)
    answers = lambda do |env|
      RubySpec::Phone.devices("ios", root:, work: "/w", env:).first.instance_variable_get(:@answer_prompts)
    end

    assert answers.call({ "CI" => "true" })
    refute answers.call({})
    refute answers.call({ "CI" => "" })
  end

  # A Run on +name+ of the results +text+, and of methods that are all
  # implemented.
  private def run_of(name, text = NOTHING_FAILED, implemented: %w[File.open])
    RubySpec::Run.new(name:, flags: [], results: [RubySpec::Result.parse("security", text)], listed: {}, method_list: RubySpec::MethodList.new(implemented:, unimplemented: []))
  end

  FAILED = NOTHING_FAILED.sub("exceptions:\n", "exceptions:\n- \"Random.rand differs FAILED\\nExpected 1\"\n")

  # A phone's check runs in its app, and every other platform's with the
  # desktops' check, each in its folder of tmp/ruby-spec, and each run is
  # reported before the next starts.
  def test_main_checks_a_phone_on_its_device_and_any_other_ruby_as_the_desktops_do
    Dir.mktmpdir do |root|
      calls = []
      out = StringIO.new
      desktop = lambda do |platform, root:, work:, opt_in:, flags:|
        calls << [platform, work.delete_prefix(root), opt_in, flags]
        run_of(platform)
      end

      runs = RubySpec.main("x86_64-linux", opt_in: true, root:, phone: RubySpec::Phone, desktop:, out:)

      assert_equal [run_of("x86_64-linux")], runs
      assert_equal [["x86_64-linux", "/tmp/ruby-spec/x86_64-linux-optin", true, []]], calls
      assert_includes out.string, "ruby/spec on the x86_64-linux ruby:\n  security: 13 files"
      reported = []
      fake = Module.new
      fake.const_set(:PLATFORMS, RubySpec::Phone::PLATFORMS)
      fake.define_singleton_method(:devices) { |platform, root:, work:| [34, 37].map { |api| [api, platform, work.delete_prefix(root)] } }
      check = lambda do |platform, device:, root:, work:, opt_in:, out:|
        reported << out.string.scan(/API \d+/)
        calls << [platform, device, work.delete_prefix(root), opt_in]
        run_of("android API #{device.first}", FAILED)
      end
      fake.define_singleton_method(:check) { |*arguments, **options| check.call(*arguments, **options) }
      out = StringIO.new

      runs = RubySpec.main("android", opt_in: false, root:, phone: fake, out:)

      assert_equal ["android API 34", "android API 37"], runs.map(&:name)
      assert_equal [[], ["API 34"] * 2], reported
      assert_equal [
        ["android", [34, "android", "/tmp/ruby-spec/android/device"], "/tmp/ruby-spec/android/check", false],
        ["android", [37, "android", "/tmp/ruby-spec/android/device"], "/tmp/ruby-spec/android/check", false],
      ], calls.drop(1)
    end
  end

  # A release's check runs ruby/spec on each ruby that holds its own
  # files: the default ruby, and the opt-in ruby only where it holds more
  # than the default ruby, phones and all; a run that fails fails it.
  def test_a_release_checks_the_opt_in_ruby_only_where_it_holds_more
    checked = []
    main = lambda do |platform, opt_in:, root:|
      checked << [platform, opt_in, root]
      [run_of(platform, opt_in ? FAILED : NOTHING_FAILED)]
    end
    ios = -> (platform) { platform == "ios" }

    assert_equal 0, RubySpec.command(%w[x64-mingw-ucrt released], root: "/r", main:, holds_more: ios)
    assert_equal 1, RubySpec.command(%w[ios released], root: "/r", main:, holds_more: ios)
    assert_equal 1, RubySpec.command(%w[android optin], root: "/r", main:, holds_more: ios)
    assert_equal 0, RubySpec.command(%w[android], root: "/r", main:, holds_more: ios)
    assert_equal [["x64-mingw-ucrt", false, "/r"], ["ios", false, "/r"], ["ios", true, "/r"], ["android", true, "/r"], ["android", false, "/r"]], checked
    assert_nil RubySpec.command(%w[android both], root: "/r", main:, holds_more: ios)
    assert_nil RubySpec.command(%w[android optin more], root: "/r", main:, holds_more: ios)
    assert_nil RubySpec.command([], root: "/r", main:, holds_more: ios)
  end

  # Whoever reads the check learns that an agent mustn't list what it found.
  def test_the_command_says_who_may_list_what_it_found
    main = -> (*, **) { [run_of("ios").with(method_list: RubySpec::MethodList.new(implemented: %w[File.open], unimplemented: %w[Process.fork]))] }
    out = StringIO.new

    assert_equal 1, RubySpec.command(%w[ios], root: "/r", main:, holds_more: -> (_) { false }, out:)
    assert_equal RubySpec::UNLISTED, out.string
  end

  # Both rubies pass, and the default one lacks what the opt-in one has:
  # each run of the default ruby is compared with the same run of the
  # opt-in ruby, on the same device.
  def test_a_release_whose_two_rubies_differ_fails
    main = lambda do |_platform, opt_in:, **|
      ["android API 34", "android API 37"].map { |name| run_of(name, implemented: ["File.open", *("String#crypt" if opt_in && name.end_with?("37"))]) }
    end
    out = StringIO.new

    assert_equal 1, RubySpec.command(%w[android released], root: "/r", main:, holds_more: -> (_) { true }, out:)
    assert_equal "::error::on android API 37, only the opt-in ruby implements the method String#crypt\n#{RubySpec::DIFFERENT}", out.string
  end

  # Whether an opt-in ruby holds more is its platform's recipe's answer.
  def test_whether_an_opt_in_ruby_holds_more_is_its_recipes_answer
    assert RubySpec.holds_more?("x86_64-linux")
    without_gmp { refute RubySpec.holds_more?("ios") }
  end
end
