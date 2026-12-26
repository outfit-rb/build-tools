# frozen_string_literal: true

require "fileutils"
require "json"
require "tmpdir"

module RubySpec
  module Phone
    # Apple's Simulator, of iOS or of visionOS, as a device Phone runs
    # ruby/spec on: an app made of the iOS ruby's slice for it, installed on
    # a simulated iPhone or Vision Pro that the check creates, boots, and
    # deletes, all with Xcode's simctl.
    #
    # The app is made as an app's build makes one from the ruby's
    # XCFramework (RubyBuilder::IOS): OutfittedRuby.framework in its
    # Frameworks folder, each extension a framework of its own beside it,
    # under the name the slice's outfit.links gives, with a link at the
    # extension's path under lib/ruby, where Ruby requires it from, and the
    # slice's Ruby, headers, and CA certificates in the app's bundle. Its
    # program is app.c, compiled with Xcode's compiler for the Simulator,
    # linked with a library that gives the app what an iPhone's app gets and
    # the Simulator's doesn't (simulator_device.c), and every bundle and
    # library is signed ad hoc, as Xcode signs an app for the Simulator.
    # The Simulator keeps the app's data container in a folder of the
    # Mac's, so ruby/spec goes there, and each launch's files are read
    # there, with no tool in between.
    class Simulator
      # What iOS knows the app by, and its program's name.
      NAME = "RubySpec"
      IDENTIFIER = "#{RubyBuilder::Mobile::IDENTIFIER}.#{NAME}".freeze

      # How many of the frames of Ruby's thread a launch that didn't finish
      # gives, the innermost: those name the call it waits in.
      FRAMES = 25

      # MSpec's configuration for the app (ios.mspec).
      CONFIGURATION = File.join(__dir__, "ios.mspec")

      # What answers macOS's local network prompt for the app.
      LOCAL_NETWORK = File.join(__dir__, "local_network.applescript")

      # The library that answers, in the app, as an iPhone does where the
      # Simulator doesn't (simulator_device.c), and the name it is linked
      # by.
      DEVICE_LIBRARY = "SimulatorDevice"
      DEVICE_SOURCE = File.join(__dir__, "simulator_device.c")

      # A gem's C extension (app_extension.c), the framework that holds it
      # in the app, and the path in the app that Ruby loads it from.
      EXTENSION_SOURCE = File.join(__dir__, "app_extension.c")
      EXTENSION_FRAMEWORK = "gem.app_extension.bundle"
      EXTENSION = File.join("program", "app_extension.bundle")

      attr_reader :folder

      # What the check calls each system's Simulator in its reports, where
      # visionOS's names iOS too, whose list of exceptions judges it; the
      # platform simctl gives the system's runtimes; and what the app's
      # Info.plist says of the system's devices, whose family is 1 for an
      # iPhone, 2 for an iPad, and 7 for a Vision Pro.
      SYSTEMS = {
        "iOS" => { name: "ios", simctl: "iOS", info: { "LSRequiresIPhoneOS" => true, "UIDeviceFamily" => [1, 2] } },
        "visionOS" => { name: "ios (visionOS)", simctl: "xrOS", info: { "UIDeviceFamily" => [7] } },
      }.freeze

      # A Simulator of version +runtime+ (such as 26.5) of the system of
      # +target+ (RubyBuilder::Mobile::Target), whose slice of the ruby its
      # app is made of in +work+, simulating +device+ (such as iPhone 17),
      # with commands run by +shell+ (Shell). With +answer_prompts+, the
      # simulator answers macOS's local network
      # prompt for the app (see #open); without it, whoever is at the Mac
      # does. A launch that is tried again is warned of on +out+.
      def initialize(target:, shell:, work:, runtime:, device:, answer_prompts:, out: $stdout)
        @target = target
        @out = out
        @shell = shell
        @answer_prompts = answer_prompts
        @work = work
        @runtime = runtime
        @device = device
      end

      def name
        facts.fetch(:name)
      end

      # Makes the app from the ruby unpacked in the folder +ruby+, boots a
      # new simulator, installs the app, and puts ruby/spec from the folder
      # +specs+ (with ruby/ and mspec/) in the app's data container, with
      # the C API specs' extensions compiled (CApi) beside it. With
      # +answer_prompts+, osascript allows the app the local network
      # whenever macOS asks, until the simulator closes
      # (local_network.applescript).
      def open(ruby, specs, version:)
        app = make_app(File.join(ruby, "OutfittedRuby.xcframework", @target.slice))
        @udid = @shell.capture("xcrun", "simctl", "create", "outfit-ruby-spec-#{Process.pid}", device_type, runtime_identifier).strip
        @shell.run("xcrun", "simctl", "boot", @udid)
        @shell.run("xcrun", "simctl", "bootstatus", @udid, "-b")
        @prompts = @shell.start("osascript", LOCAL_NETWORK, NAME) if @answer_prompts
        @shell.run("xcrun", "simctl", "install", @udid, app)
        @bundle = container("app")
        @folder = container("data")
        FileUtils.cp_r(specs, File.join(@folder, "spec"))
        CApi.new(File.join(@folder, "spec"), version:, extension: "bundle").compile { |source, output| compile_extension(@bundle, source, output) }
        FileUtils.cp(CONFIGURATION, @folder)
        @temporary = Dir.mktmpdir("rs", "/tmp")
      end

      # Stops answering the app's prompts, and shuts the simulator down
      # and deletes it.
      def close
        return unless @udid

        @shell.stop(@prompts) if @prompts
        @shell.run("xcrun", "simctl", "shutdown", @udid)
        @shell.run("xcrun", "simctl", "delete", @udid)
        FileUtils.rm_rf(Array(@temporary))
      end

      def specs
        File.join(@folder, "spec", "ruby")
      end

      def ruby
        File.join(@bundle, "bin", "ruby")
      end

      # The path that the app's Ruby requires its gem's extension from.
      def extension
        File.join(@bundle, EXTENSION)
      end

      def configuration
        [File.join(@folder, File.basename(CONFIGURATION))]
      end

      # A folder under /tmp, which the Simulator's apps write to as the
      # Mac's programs do: MSpec makes UNIX sockets there, whose paths hold
      # at most 104 bytes, and the data container's path alone has some 150.
      def temporary(directory)
        File.join(@temporary, directory)
      end

      def write(name, text)
        File.write(File.join(@folder, name), text)
      end

      def read(name)
        path = File.join(@folder, name)
        File.file?(path) ? File.read(path) : nil
      end

      # What sample found the app's Ruby doing when its last launch didn't
      # finish, or nil. The Simulator's own log of the app is os_log's,
      # which holds nothing of Ruby's output, and an example that holds
      # Ruby's lock on its VM keeps MSpec's --timeout from naming it, so
      # the stack of the thread that runs Ruby is what says where it is.
      attr_reader :log

      # What simctl terminate exits with (ESRCH) for an app that isn't
      # running: "found nothing to terminate".
      NOTHING_TO_TERMINATE = 3

      # The file the app makes before anything else (app.c).
      STARTED = "started"

      # The longest the Simulator may take to start the app, in seconds.
      # A launch that had started no app had still not returned after 300
      # (outfit-rb/build-tools#118).
      START_SECONDS = 300

      # How many times a launch that started no app is tried.
      ATTEMPTS = 3

      # What a launch leaves in the app's folder, none of which the next
      # one may be judged by.
      LEFT = [STARTED, "status", "output.txt"].freeze

      # Where simctl launch writes, in the work folder.
      LAUNCH_OUTPUT = "launch.txt"

      # Launches the app, and waits for it with simctl, which returns once
      # the app's process ends. A launch in which the app never started is
      # tried again, ATTEMPTS times in all, with a warning for each, since
      # it says nothing of the ruby; one in which the app started is judged
      # by what it left, whatever that is.
      def launch(seconds)
        ATTEMPTS.times do |attempt|
          status = launch_once(seconds)
          return status if File.file?(File.join(@folder, STARTED))

          @out.puts "::warning::launch #{attempt + 1} of #{ATTEMPTS}: the Simulator never started the app; simctl launch wrote: #{launch_output}"
        end
        @log = "the Simulator never started the app in #{ATTEMPTS} launches; simctl launch wrote, the last time: #{launch_output}"
        nil
      end

      # One launch of the app, and the status it wrote, or nil. An app
      # still running at the deadline is sampled before it is ended. An
      # app that ended while the check sampled it, or after the wait ran
      # out, has nothing to end, which isn't a failure.
      private def launch_once(seconds)
        LEFT.each { |name| FileUtils.rm_f(File.join(@folder, name)) }
        @log = nil
        pid = @shell.start("xcrun", "simctl", "launch", "--console-pty", "--terminate-running-process", @udid, IDENTIFIER,
          out: File.join(@work, LAUNCH_OUTPUT))
        unless ended?(pid, seconds)
          @log = sample
          @shell.stop(pid)
          @shell.run("xcrun", "simctl", "terminate", @udid, IDENTIFIER, accepting: [NOTHING_TO_TERMINATE])
        end
        status = read("status")
        status && Integer(status)
      end

      # Whether the launch +pid+ ended within +seconds+, waiting no longer
      # than START_SECONDS for one in which the app hasn't started.
      private def ended?(pid, seconds)
        start = [seconds, START_SECONDS].min
        return true if @shell.wait(pid, start)

        File.file?(File.join(@folder, STARTED)) && @shell.wait(pid, seconds - start)
      end

      # What the last simctl launch wrote, which holds what the app or
      # dyld wrote before Ruby's output went to the app's folder.
      private def launch_output
        path = File.join(@work, LAUNCH_OUTPUT)
        text = File.file?(path) ? File.read(path).strip : ""
        text.empty? ? "(nothing)" : text
      end

      # The frames of the thread that runs Ruby in the app's process, as
      # macOS's sample finds them, innermost last. The simulator's launchd
      # lists the app's pid; simctl launch writes it only once it ends.
      private def sample
        list = @shell.capture("xcrun", "simctl", "spawn", @udid, "launchctl", "list")
        pid = list[/^(\d+)\t\S+\tUIKitApplication:#{Regexp.escape(IDENTIFIER)}\[/, 1]
        return "the simulator's launchd listed no process of the app, so sample couldn't read its threads" unless pid

        report = File.join(@work, "sample.txt")
        @shell.capture("sample", pid, "1", "-file", report)
        "sample found the thread that runs Ruby in, innermost last:\n#{Simulator.ruby_frames(File.read(report)).last(FRAMES).join("\n")}\n"
      rescue Shell::Failure => e
        "the check couldn't read the app's threads: #{e.message}"
      end

      # The frames, outermost first, of the thread in +report+, sample's
      # report, that runs Ruby (ruby_run_node), each as sample names it.
      def self.ruby_frames(report)
        threads = report.split(/^ {4}\d+ Thread_/).drop(1)
        thread = threads.find { |each| each.include?(" ruby_run_node ") }.to_s
        thread.scan(/^ {4}[+!:| ]*\d+ (.+?) {2}\[0x\h+\]$/).flatten.map { |frame| frame.squeeze(" ") }
      end

      # What SYSTEMS gives the target's system.
      private def facts
        SYSTEMS.fetch(@target.system.name)
      end

      # The identifier of the runtime of the target's system at @runtime
      # among those Xcode has.
      private def runtime_identifier
        runtimes = JSON.parse(@shell.capture("xcrun", "simctl", "list", "runtimes", "--json")).fetch("runtimes")
        found = runtimes.find { |each| each["platform"] == facts.fetch(:simctl) && each["version"] == @runtime && each["isAvailable"] }
        found&.fetch("identifier") or
          raise Shell::Failure, "Xcode has no #{@target.system.name} #{@runtime} Simulator runtime; it has #{runtimes.map { |each| each.fetch('name') }.join(', ')}"
      end

      # The identifier of the device type named @device.
      private def device_type
        types = JSON.parse(@shell.capture("xcrun", "simctl", "list", "devicetypes", "--json")).fetch("devicetypes")
        types.find { |each| each["name"] == @device }&.fetch("identifier") or raise Shell::Failure, "Xcode simulates no #{@device}"
      end

      private def container(kind)
        @shell.capture("xcrun", "simctl", "get_app_container", @udid, IDENTIFIER, kind).strip
      end

      # The app, made in the work folder from the XCFramework's +slice+.
      private def make_app(slice)
        app = File.join(@work, "#{NAME}.app")
        FileUtils.rm_rf(app)
        FileUtils.mkdir_p(File.join(app, "Frameworks"))
        FileUtils.cp_r(File.join(slice, "OutfittedRuby.framework"), File.join(app, "Frameworks"))
        %w[lib include libexec].each { |folder| FileUtils.cp_r(File.join(slice, folder), File.join(app, folder)) }
        File.readlines(File.join(slice, RubyBuilder::IOS::LINKS), chomp: true).each { |line| link(app, *line.split("\t")) }
        FileUtils.mkdir_p(File.dirname(File.join(app, EXTENSION)))
        compile_extension(app, EXTENSION_SOURCE, File.join(app, EXTENSION))
        link(app, EXTENSION_FRAMEWORK, EXTENSION)
        device_library = File.join(app, "Frameworks", "lib#{DEVICE_LIBRARY}.dylib")
        @shell.run(*compiler, "-dynamiclib", "-install_name", "@rpath/#{File.basename(device_library)}", DEVICE_SOURCE, "-o", device_library)
        @shell.run(*compiler, "-I#{File.join(slice, 'OutfittedRuby.framework', 'Headers')}", "-F#{File.join(app, 'Frameworks')}", "-framework",
          RubyBuilder::IOS::FRAMEWORK, "-L#{File.dirname(device_library)}", "-Wl,-needed-l#{DEVICE_LIBRARY}", "-Wl,-rpath,@executable_path/Frameworks",
          File.join(__dir__, "app.c"), "-o", File.join(app, NAME))
        plist(Simulator.info(@target), File.join(app, "Info.plist"))
        [*Dir.glob(File.join(app, "Frameworks", "*.framework")), device_library].each { |library| @shell.run("codesign", "--force", "--sign", "-", library) }
        @shell.run("codesign", "--force", "--sign", "-", app)
        app
      end

      # Puts the library outfit.links names +name+ at +path+ in the app: a
      # framework of the extension's file there, with a link to it in its
      # place, or for Ruby's own library a link to OutfittedRuby.framework.
      # An extension a gem installs twice has one name for both paths.
      private def link(app, name, path)
        target = File.join(app, path)
        binary = File.join(app, "Frameworks", "#{name}.framework", name)
        if name == RubyBuilder::IOS::FRAMEWORK || File.file?(binary)
          FileUtils.rm_f(target)
        else
          FileUtils.mkdir_p(File.dirname(binary))
          FileUtils.mv(target, binary)
          plist(RubyBuilder::IOS.info(name, version: "1.0", target: @target), File.join(File.dirname(binary), "Info.plist"))
        end
        FileUtils.mkdir_p(File.dirname(target))
        File.symlink(Pathname.new(binary).relative_path_from(Pathname.new(File.dirname(target))).to_s, target)
      end

      # Compiles the C extension +source+ into the dynamic library +output+,
      # linked against the OutfittedRuby of +app+, as configure links each
      # extension on iOS (RubyBuilder::IOSCrossBuild, target_options).
      private def compile_extension(app, source, output)
        headers = File.join(app, "Frameworks", "OutfittedRuby.framework", "Headers")
        @shell.run(*compiler, "-dynamiclib", "-I#{headers}", "-I#{File.dirname(source)}", "-F#{File.join(app, 'Frameworks')}", "-framework",
          RubyBuilder::IOS::FRAMEWORK, source, "-o", output)
      end

      private def compiler
        path, clang = [%w[--show-sdk-path], %w[--find clang]].map { |asked| @shell.capture("xcrun", "--sdk", @target.sdk, *asked).strip }
        [clang, "-target", @target.triple, "-isysroot", path]
      end

      # Writes the Hash +info+ as the property list +path+, with plutil.
      private def plist(info, path)
        json = "#{path}.json"
        File.write(json, JSON.generate(info))
        @shell.run("plutil", "-convert", "xml1", "-o", path, json)
        File.delete(json)
      end

      # The Info.plist of the app for +target+: what installing it on the
      # Simulator reads.
      def self.info(target)
        {
          "CFBundleExecutable" => NAME,
          "CFBundleIdentifier" => IDENTIFIER,
          "CFBundleInfoDictionaryVersion" => "6.0",
          "CFBundleName" => NAME,
          "CFBundlePackageType" => "APPL",
          "CFBundleShortVersionString" => "1.0",
          "CFBundleSupportedPlatforms" => [target.bundle_platform],
          "CFBundleVersion" => "1",
          "MinimumOSVersion" => target.system.minimum,
          **SYSTEMS.fetch(target.system.name).fetch(:info),
        }
      end
    end
  end
end
