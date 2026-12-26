# frozen_string_literal: true

require "json"
require_relative "test_helper"
require_relative "support/shell_recorder"
require_relative "../tasks/ruby_spec"

# The app the iOS ruby's ruby/spec runs in, and the simulator it runs
# on, asserted on the files the app is made of and the commands that
# would make and drive it: a recorder takes the place of xcrun, so no
# simulator starts, and the test runs on every system.
class RubySpecSimulatorTest < Minitest::Test
  RUNTIMES = {
"runtimes" => [
  { "platform" => "iOS", "version" => "24.1", "isAvailable" => true, "identifier" => "iOS-24-1", "name" => "iOS 24.1" },
  { "platform" => "iOS", "version" => "24.5", "isAvailable" => true, "identifier" => "iOS-24-5", "name" => "iOS 24.5" },
  { "platform" => "xrOS", "version" => "24.5", "isAvailable" => true, "identifier" => "xrOS-24-5", "name" => "visionOS 24.5" },
  ],
}.freeze

  DEVICE_TYPES = { "devicetypes" => [{ "name" => "iPhone 17", "identifier" => "iPhone-17" }, { "name" => "Apple Vision Pro", "identifier" => "Vision-Pro" }] }.freeze

  SLICE_LIBRARY = "4.0.0/arm64-darwin"

  def setup
    @root = Dir.mktmpdir
    @ruby = File.join(@root, "ruby")
    @bundle = File.join(@root, "bundle")
    @data = File.join(@root, "data")
    [@bundle, @data].each { |folder| FileUtils.mkdir_p(folder) }
    slice = File.join(@ruby, "OutfittedRuby.xcframework", "ios-arm64-simulator")
    {
      "OutfittedRuby.framework/OutfittedRuby" => "ruby",
      "OutfittedRuby.framework/Headers/ruby.h" => "",
      "lib/ruby/#{SLICE_LIBRARY}/openssl.bundle" => "openssl",
      "lib/ruby/gems/4.0.0/gems/json-2.0/lib/json/ext/parser.bundle" => "parser",
      "lib/ruby/gems/4.0.0/extensions/arm64-darwin/4.0.0/json-2.0/json/ext/parser.bundle" => "parser",
      "include/ruby-4.0.0/ruby.h" => "",
      "libexec/cert.pem" => "",
      "outfit.links" => "OutfittedRuby\tlib/libruby.dylib\n" \
        "outfittedrubyext.openssl.bundle\tlib/ruby/#{SLICE_LIBRARY}/openssl.bundle\n" \
        "outfittedrubyext.json.ext.parser.bundle\tlib/ruby/gems/4.0.0/gems/json-2.0/lib/json/ext/parser.bundle\n" \
        "outfittedrubyext.json.ext.parser.bundle\tlib/ruby/gems/4.0.0/extensions/arm64-darwin/4.0.0/json-2.0/json/ext/parser.bundle\n",
    }.each { |path, text| write(File.join(slice, path), text) }
    @specs = File.join(@root, "specs")
    write(File.join(@specs, "ruby", "optional", "capi", "ext", "array_spec.c"), "")
    write(File.join(@specs, "mspec", "bin", "mspec-run"), "")
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def write(path, text)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end

  def shell(answers: {}, **)
    ShellRecorder.new({
      %w[xcrun --sdk iphonesimulator --show-sdk-path] => "/sdk\n",
      %w[xcrun --sdk iphonesimulator --find clang] => "/xcode/clang\n",
      %w[xcrun simctl list runtimes] => JSON.generate(RUNTIMES),
      %w[xcrun simctl list devicetypes] => JSON.generate(DEVICE_TYPES),
      %w[xcrun simctl create] => "UDID\n",
      %w[xcrun simctl get_app_container UDID org.setdef.outfit.RubySpec app] => "#{@bundle}\n",
      %w[xcrun simctl get_app_container UDID org.setdef.outfit.RubySpec data] => "#{@data}\n",
      # The compiler writes what it was told to.
      %w[/xcode/clang] => -> (command) { File.write(command.last, "") },
    }.merge(answers), **)
  end

  # The ruby's slices for the iOS Simulator and for visionOS's.
  TARGET, VISION = RubyBuilder::Mobile::PLATFORMS.fetch("ios").targets.select(&:simulator?)

  def simulator(shell, runtime: "24.5", answer_prompts: true, target: TARGET, device: "iPhone 17")
    @out = StringIO.new
    RubySpec::Phone::Simulator.new(name: "ios", target:, shell:, work: File.join(@root, "work"), runtime:, device:, answer_prompts:, out: @out)
  end

  # What a launch does in the app: each of +launches+ in turn, the last
  # for every launch after it, gives the files the app writes and what
  # simctl launch writes.
  def app_leaves(*launches)
    -> (command) do
      next unless command.include?("launch")

      files, written = (launches.size > 1) ? launches.shift : launches.first
      files.each { |name, text| File.write(File.join(@data, name), text) }
      File.write(File.join(@root, "work", "launch.txt"), written.to_s)
    end
  end

  STARTED = { "started" => "" }.freeze
  NEVER_STARTED = [{}, "An error was encountered processing the command.\n"].freeze

  def launches(shell)
    shell.commands.count { |command| command.first(3) == %w[xcrun simctl launch] }
  end

  def opened(shell = self.shell, **)
    device = simulator(shell, **)
    device.open(@ruby, @specs, version: "4.0.0")
    device
  end

  def app
    File.join(@root, "work", "RubySpec.app")
  end

  # Each extension becomes a framework of its own, as an app's build
  # makes it from outfit.links, with a link where Ruby requires it from;
  # one a gem installs twice is one framework, and Ruby's library is the
  # framework it is.
  def test_the_app_holds_each_extension_as_a_framework_with_a_link_where_ruby_requires_it
    opened

    framework = File.join(app, "Frameworks", "outfittedrubyext.openssl.bundle.framework")
    assert_equal "openssl", File.read(File.join(framework, "outfittedrubyext.openssl.bundle"))
    assert_equal "../../../../Frameworks/outfittedrubyext.openssl.bundle.framework/outfittedrubyext.openssl.bundle",
      File.readlink(File.join(app, "lib", "ruby", SLICE_LIBRARY, "openssl.bundle"))
    parser = "outfittedrubyext.json.ext.parser.bundle.framework/outfittedrubyext.json.ext.parser.bundle"
    assert(%w[gems/json-2.0/lib/json/ext extensions/arm64-darwin/4.0.0/json-2.0/json/ext].all? do |folder|
      File.readlink(File.join(app, "lib", "ruby", "gems", "4.0.0", folder, "parser.bundle")).end_with?("Frameworks/#{parser}")
    end)
    assert_equal "../Frameworks/OutfittedRuby.framework/OutfittedRuby", File.readlink(File.join(app, "lib", "libruby.dylib"))
    assert File.file?(File.join(app, "libexec", "cert.pem"))
  end

  # A gem's extension is a framework too, with a link where the app's
  # program requires it from.
  def test_the_app_holds_a_gems_extension_compiled_against_the_rubys_headers
    shell = self.shell
    device = opened(shell)

    compile = shell.commands.find { |command| command.include?(RubySpec::Phone::Simulator::EXTENSION_SOURCE) }
    assert_equal ["-o", File.join(app, "program", "app_extension.bundle")], compile.last(2)
    assert_includes compile, "-I#{File.join(app, 'Frameworks', 'OutfittedRuby.framework', 'Headers')}"
    assert_equal "../Frameworks/gem.app_extension.bundle.framework/gem.app_extension.bundle", File.readlink(File.join(app, "program", "app_extension.bundle"))
    assert shell.ran?("codesign", "--force", "--sign", "-", File.join(app, "Frameworks", "gem.app_extension.bundle.framework"))
    assert_equal File.join(@bundle, "program", "app_extension.bundle"), device.extension
  end

  def test_the_app_is_compiled_for_the_simulator_and_signed_and_installed_on_a_new_simulator_of_the_pinned_runtime
    shell = self.shell
    opened(shell)

    compile = shell.commands.find { |command| command.last == File.join(app, "RubySpec") }
    assert_equal ["/xcode/clang", "-target", "arm64-apple-ios15.0-simulator", "-isysroot", "/sdk"], compile.first(5)
    assert_equal ["-o", File.join(app, "RubySpec")], compile.last(2)
    assert shell.ran?("codesign", "--force", "--sign", "-", app)
    assert shell.ran?("xcrun", "simctl", "create", "outfit-ruby-spec-#{Process.pid}", "iPhone-17", "iOS-24-5")
    assert shell.ran?("xcrun", "simctl", "install", "UDID", app)
  end

  # visionOS's app is made of the ruby's slice for its Simulator, with
  # its compiler, and runs on a Vision Pro of a runtime that simctl gives
  # the platform xrOS.
  def test_a_visionos_app_is_made_of_its_slice_and_installed_on_a_vision_pro
    make_visionos_slice
    plists = []
    shell = self.shell(answers: {
      %w[xcrun --sdk xrsimulator --show-sdk-path] => "/visionos\n",
      %w[xcrun --sdk xrsimulator --find clang] => "/xcode/clang\n",
      %w[plutil] => -> (command) { plists << JSON.parse(File.read(command.last)) },
    })
    opened(shell, target: VISION, device: "Apple Vision Pro")

    compile = shell.commands.find { |command| command.last == File.join(app, "RubySpec") }
    assert_equal ["/xcode/clang", "-target", "arm64-apple-xros1.0-simulator", "-isysroot", "/visionos"], compile.first(5)
    assert shell.ran?("xcrun", "simctl", "create", "outfit-ruby-spec-#{Process.pid}", "Vision-Pro", "xrOS-24-5")
    assert_equal [["XRSimulator"]], plists.map { |plist| plist.fetch("CFBundleSupportedPlatforms") }.uniq
    assert_equal RubySpec::Phone::Simulator.info(VISION), plists.last
  end

  # Gives the ruby the slice of #setup for visionOS's Simulator, and none
  # for iOS's.
  def make_visionos_slice
    slices = File.join(@ruby, "OutfittedRuby.xcframework")
    FileUtils.mv(File.join(slices, TARGET.slice), File.join(slices, VISION.slice))
  end

  def test_a_visionos_runtime_xcode_lacks_fails_though_it_has_an_ios_one_of_that_version
    make_visionos_slice
    shell = self.shell(answers: { %w[xcrun --sdk xrsimulator --find clang] => "/xcode/clang\n" })

    error = assert_raises(RubySpec::Phone::Shell::Failure) { simulator(shell, runtime: "24.1", target: VISION, device: "Apple Vision Pro").open(@ruby, @specs, version: "4.0.0") }

    assert_equal "Xcode has no visionOS 24.1 Simulator runtime; it has iOS 24.1, iOS 24.5, visionOS 24.5", error.message
  end

  # The Simulator has no user for its app's process, where an iPhone has
  # mobile, so Libc's getgroups fails and the examples of Process.groups and
  # Process.euid= that need one fail with it. dyld applies a library's
  # replacements to every library the app loads, and never those of the
  # app's program, so they are a library that the app is linked with. The
  # library fails each start of a program too, as an iPhone does.
  def test_the_app_is_linked_with_a_library_that_answers_as_an_iphone_does_where_the_simulator_doesnt
    shell = self.shell
    opened(shell)

    library = File.join(app, "Frameworks", "libSimulatorDevice.dylib")
    made = shell.commands.index { |command| command.include?(RubySpec::Phone::Simulator::DEVICE_SOURCE) }
    assert_equal ["-dynamiclib", "-install_name", "@rpath/libSimulatorDevice.dylib", RubySpec::Phone::Simulator::DEVICE_SOURCE, "-o", library],
      shell.commands.fetch(made).last(6)
    program = shell.commands.index { |command| command.last == File.join(app, "RubySpec") }
    assert_operator made, :<, program
    assert_includes shell.commands.fetch(program), "-Wl,-needed-lSimulatorDevice"
    assert_includes shell.commands.fetch(program), "-L#{File.dirname(library)}"
    assert_includes shell.commands.fetch(program), "-Wl,-rpath,@executable_path/Frameworks"
    assert_operator shell.commands.index(["codesign", "--force", "--sign", "-", library]), :<, shell.commands.index(["codesign", "--force", "--sign", "-", app])
    assert File.file?(RubySpec::Phone::Simulator::DEVICE_SOURCE)
  end

  # macOS asks whether the Simulator's app may use the local network at
  # a time the check can't know, so osascript answers from before the
  # app is installed until the simulator closes.
  def test_the_local_network_prompt_naming_the_app_is_answered_from_before_the_app_is_installed
    shell = self.shell
    opened(shell)

    answering = shell.commands.index(["osascript", RubySpec::Phone::Simulator::LOCAL_NETWORK, "RubySpec"])
    assert_operator answering, :<, shell.commands.index { |command| command.first(3) == %w[xcrun simctl install] }
    assert File.file?(RubySpec::Phone::Simulator::LOCAL_NETWORK)
  end

  # Whoever is at a Mac the check runs on answers its prompts, and
  # a click the check made for them would decide what they didn't.
  def test_a_simulator_not_told_to_answer_prompts_starts_no_osascript_and_has_nothing_to_stop
    shell = self.shell
    opened(shell, answer_prompts: false).close

    assert_empty(shell.commands.select { |command| command.first == "osascript" })
    refute shell.ran?(:stop)
    assert shell.ran?("xcrun", "simctl", "install", "UDID", app)
    assert shell.ran?("xcrun", "simctl", "delete", "UDID")
  end

  def test_closing_stops_answering_the_local_network_prompt_before_the_simulator_shuts_down
    shell = self.shell
    opened(shell).close

    assert_operator shell.commands.index([:stop, 7]), :<, shell.commands.index(%w[xcrun simctl shutdown UDID])
  end

  def test_closing_a_simulator_that_didnt_boot_deletes_it_with_nothing_answering_to_stop
    shell = self.shell(answers: { %w[xcrun simctl boot] => ShellRecorder::Exits.new(1) })
    device = simulator(shell)
    assert_raises(RubySpec::Phone::Shell::Failure) { device.open(@ruby, @specs, version: "4.0.0") }

    device.close

    assert shell.ran?("xcrun", "simctl", "delete", "UDID")
    refute shell.ran?(:stop)
  end

  def test_the_specs_go_in_the_apps_data_with_the_c_api_extensions_compiled_against_the_installed_ruby
    shell = self.shell
    device = opened(shell)

    assert File.file?(File.join(@data, "spec", "mspec", "bin", "mspec-run"))
    assert_equal File.join(@data, "spec", "ruby"), device.specs
    compile = shell.commands.find { |command| command.include?(File.join(@data, "spec", "ruby", "optional", "capi", "ext", "array_spec.c")) }
    assert_equal ["-o", File.join(@data, "spec", "ruby", "ext", "ruby", "4.0.0", "array_spec.bundle")], compile.last(2)
    assert_includes compile, "-F#{File.join(@bundle, 'Frameworks')}"
    assert_equal [File.join(@data, "ios.mspec")], device.configuration
    assert File.file?(device.configuration.first)
    assert_equal File.join(@bundle, "bin", "ruby"), device.ruby
    assert_match %r{\A/tmp/rs.*/core\z}, device.temporary("core")
  ensure
    device&.close
  end

  def test_a_launch_waits_for_the_app_and_reads_the_status_it_wrote
    device = opened(shell(on_start: app_leaves([STARTED.merge("status" => "1\n")])))
    device.write("arguments", "-e\n")

    assert_equal 1, device.launch(60)
    assert_equal "-e\n", device.read("arguments")
    assert_nil device.read("core.yml")
    assert_nil device.log
  end

  def test_a_launch_that_doesnt_finish_is_ended_and_has_no_status
    shell = self.shell(finishes: false, on_start: app_leaves([STARTED]))
    device = opened(shell)
    File.write(File.join(@data, "status"), "0\n")

    assert_nil device.launch(60)
    assert shell.ran?(:stop, 7)
    assert shell.ran?("xcrun", "simctl", "terminate", "UDID", "org.setdef.outfit.RubySpec")
  end

  def test_a_launch_whose_app_ended_as_the_wait_ran_out_has_nothing_to_end_and_is_judged_by_what_it_left
    ended = shell(finishes: false, on_start: app_leaves([STARTED.merge("status" => "0\n")]),
      answers: { %w[xcrun simctl terminate] => ShellRecorder::Exits.new(3) })

    assert_equal 0, opened(ended).launch(60)
  end

  def test_a_launch_whose_app_ended_without_a_status_as_the_wait_ran_out_has_none
    ended = shell(finishes: false, on_start: app_leaves([STARTED]), answers: { %w[xcrun simctl terminate] => ShellRecorder::Exits.new(3) })

    assert_nil opened(ended).launch(60)
  end

  def test_a_launch_the_simulator_cant_end_for_another_reason_fails_the_check
    device = opened(shell(finishes: false, answers: { %w[xcrun simctl terminate] => ShellRecorder::Exits.new(148) }))

    error = assert_raises(RubySpec::Phone::Shell::Failure) { device.launch(60) }

    assert_equal "xcrun simctl terminate UDID org.setdef.outfit.RubySpec failed (exit 148)", error.message
  end

  # sample's report of an app whose Ruby waits in sleep(3) with the lock
  # on its VM held, as sample wrote it of the app on the Simulator, with
  # the frames between ruby_run_node and the C call cut.
  SAMPLE = <<~REPORT
    Call graph:
        107 Thread_233835585   DispatchQueue_1: com.apple.main-thread  (serial)
        + 107 start  (in dyld) + 6652  [0x1025a9d7c]
        +   107 main  (in RubySpec) + 184  [0x102508690]
        +     107 _pthread_join  (in libsystem_pthread.dylib) + 560  [0x1028f073c]
        107 Thread_233835606
        + 107 thread_start  (in libsystem_pthread.dylib) + 8  [0x1028e9a6c]
        +   107 run  (in RubySpec) + 388  [0x1025088dc]
        +     107 ruby_run_node  (in OutfittedRuby) + 76  [0x102da25ac]
        +       107 ???  (in OutfittedRuby)  load address 0x102cd8000 + 0xca68c  [0x102da268c]
        +         107 ???  (in outfittedrubyext.fiddle.bundle)  load address 0x10292c000 + 0x10050  [0x10293c050]
        +           107 sleep  (in libsystem_c.dylib) + 48  [0x1801b27c8]
        +             107 __semwait_signal  (in libsystem_kernel.dylib) + 8  [0x1026e7e54]
        107 Thread_233835609
        + 107 thread_start  (in libsystem_pthread.dylib) + 8  [0x1028e9a6c]

    Total number in stack (recursive counted multiple, when >=5):
  REPORT

  # launchctl list in the simulator, as it lists a running app.
  LAUNCHD = "PID\tStatus\tLabel\n-\t0\tcom.apple.springboard\n4242\t0\tUIKitApplication:org.setdef.outfit.RubySpec[98e7][rb-legacy]\n"

  def hung(sample: -> (command) { File.write(command.last, SAMPLE) }, launchd: LAUNCHD)
    shell(finishes: false, on_start: app_leaves([STARTED]),
      answers: { %w[sample] => sample, %w[xcrun simctl spawn UDID launchctl list] => launchd })
  end

  def test_a_launch_that_doesnt_finish_gives_the_frames_of_the_thread_that_runs_ruby_before_its_ended
    shell = hung
    device = opened(shell)

    device.launch(60)

    assert_equal "sample found the thread that runs Ruby in, innermost last:\n" \
      "thread_start (in libsystem_pthread.dylib) + 8\nrun (in RubySpec) + 388\nruby_run_node (in OutfittedRuby) + 76\n" \
      "??? (in OutfittedRuby) load address 0x102cd8000 + 0xca68c\n??? (in outfittedrubyext.fiddle.bundle) load address 0x10292c000 + 0x10050\n" \
      "sleep (in libsystem_c.dylib) + 48\n__semwait_signal (in libsystem_kernel.dylib) + 8\n", device.log
    sample = shell.commands.index { |command| command.first == "sample" }
    assert_equal ["sample", "4242", "1", "-file", File.join(@root, "work", "sample.txt")], shell.commands[sample]
    assert_operator sample, :<, shell.commands.index([:stop, 7])
  end

  def test_a_launch_that_doesnt_finish_says_when_sample_couldnt_read_the_app
    device = opened(hung(sample: :fail))

    device.launch(60)

    assert_equal "the check couldn't read the app's threads: sample 4242 1 -file #{File.join(@root, 'work', 'sample.txt')} failed", device.log
  end

  def test_a_launch_that_doesnt_finish_with_no_process_of_the_app_listed_says_so
    device = opened(hung(launchd: "PID\tStatus\tLabel\n"))

    device.launch(60)

    assert_equal "the simulator's launchd listed no process of the app, so sample couldn't read its threads", device.log
  end

  # The Simulator has hung on a launch without ever starting the app,
  # which says nothing of the ruby.
  def test_a_launch_the_simulator_never_started_is_tried_again_and_gives_the_status_of_the_one_that_started
    shell = self.shell(on_start: app_leaves(NEVER_STARTED, [STARTED.merge("status" => "0\n")]))
    device = opened(shell)

    assert_equal 0, device.launch(60)
    assert_equal 2, launches(shell)
    assert_equal "::warning::launch 1 of 3: the Simulator never started the app; simctl launch wrote: " \
      "An error was encountered processing the command.\n", @out.string
    assert_nil device.log
  end

  def test_a_launch_the_simulator_never_starts_has_no_status_after_three_tries_and_says_why
    shell = self.shell(on_start: app_leaves(NEVER_STARTED))
    device = opened(shell)

    assert_nil device.launch(60)
    assert_equal 3, launches(shell)
    assert_equal "the Simulator never started the app in 3 launches; simctl launch wrote, the last time: " \
      "An error was encountered processing the command.", device.log
  end

  def test_a_launch_that_hangs_without_starting_the_app_is_ended_at_the_start_limit_and_tried_again
    shell = self.shell(finishes: false, answers: { %w[xcrun simctl terminate] => ShellRecorder::Exits.new(3) })
    device = opened(shell)

    assert_nil device.launch(1800)
    assert_equal 3, launches(shell)
    assert_equal [300, 300, 300], shell.commands.filter_map { |command, _, seconds| seconds if command == :wait }
    assert_includes device.log, "simctl launch wrote, the last time: (nothing)"
  end

  def test_a_launch_whose_app_started_has_the_rest_of_its_time
    shell = self.shell(finishes: false, on_start: app_leaves([STARTED]))

    opened(shell).launch(1800)

    assert_equal [300, 1500], shell.commands.filter_map { |command, _, seconds| seconds if command == :wait }
    assert_equal 1, launches(shell)
  end

  # What the app did once it started is the ruby's, however it ended.
  def test_a_launch_whose_app_started_and_failed_or_ended_without_a_status_is_not_tried_again
    [STARTED.merge("status" => "1\n"), STARTED].zip([1, nil]).each do |files, status|
      shell = self.shell(on_start: app_leaves([files]))
      device = opened(shell)

      assert_equal [status, 1, ""], [device.launch(60), launches(shell), @out.string]
    end
  end

  def test_nothing_an_earlier_launch_left_judges_the_next_one
    device = opened(shell(on_start: app_leaves(NEVER_STARTED)))
    %w[started status output.txt].each { |name| File.write(File.join(@data, name), "0\n") }

    assert_nil device.launch(60)
    assert_nil device.read("output.txt")
  end

  def test_a_launch_that_finishes_has_nothing_to_say_of_its_end
    device = opened(shell(on_start: app_leaves([STARTED])))

    device.launch(60)

    assert_nil device.log
  end

  def test_closing_shuts_the_simulator_down_and_deletes_it
    shell = self.shell
    opened(shell).close

    assert shell.ran?("xcrun", "simctl", "shutdown", "UDID")
    assert shell.ran?("xcrun", "simctl", "delete", "UDID")
  end

  def test_closing_a_simulator_never_created_does_nothing
    shell = self.shell
    simulator(shell).close

    assert_empty shell.commands
  end

  def test_a_runtime_xcode_lacks_fails_with_the_runtimes_it_has
    error = assert_raises(RubySpec::Phone::Shell::Failure) { simulator(shell, runtime: "27.0").open(@ruby, @specs, version: "4.0.0") }

    assert_equal "Xcode has no iOS 27.0 Simulator runtime; it has iOS 24.1, iOS 24.5, visionOS 24.5", error.message
  end

  def test_a_device_xcode_doesnt_simulate_fails
    shell = self.shell(answers: { %w[xcrun simctl list devicetypes] => JSON.generate({ "devicetypes" => [] }) })

    error = assert_raises(RubySpec::Phone::Shell::Failure) { simulator(shell).open(@ruby, @specs, version: "4.0.0") }

    assert_equal "Xcode simulates no iPhone 17", error.message
  end

  def test_the_apps_info_names_its_program_and_the_simulator
    info = RubySpec::Phone::Simulator.info(TARGET)

    assert_equal ["RubySpec", "org.setdef.outfit.RubySpec", "APPL", ["iPhoneSimulator"], "15.0"],
      info.values_at("CFBundleExecutable", "CFBundleIdentifier", "CFBundlePackageType", "CFBundleSupportedPlatforms", "MinimumOSVersion")
    assert_equal [true, [1, 2]], info.values_at("LSRequiresIPhoneOS", "UIDeviceFamily")
    assert_equal ["1.0", nil, [7]], RubySpec::Phone::Simulator.info(VISION).values_at("MinimumOSVersion", "LSRequiresIPhoneOS", "UIDeviceFamily")
  end
end
