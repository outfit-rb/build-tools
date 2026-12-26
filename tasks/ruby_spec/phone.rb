# frozen_string_literal: true

require "stringio"

module RubySpec
  # All of ruby/spec on a phone's ruby, which runs only inside a program
  # that embeds it: in an app (app.c) on the Simulator of iOS or of
  # visionOS (Simulator), or on Android's emulator
  # (Emulator), each a device. MSpec runs each
  # directory in a launch of its own, as a desktop's bin/ruby runs each
  # in a process of its own, with the same arguments and the same YAML
  # results, which the device hands back for Result.parse; so the phones'
  # failures are judged by their lists in RubySpec::LISTED, as every other
  # platform's are.
  #
  # A device puts the app's files where the app reads them, and answers:
  #
  # - +name+, how a report names the device: the platform, and for
  #   Android the API level of the emulator's image;
  # - +folder+, the app's folder of files, as the app sees it, where
  #   +write+ puts a file and +read+ reads one (nil when it isn't there);
  # - +specs+, ruby/spec's folder, as the app sees it;
  # - +ruby+, the Ruby under test as RbConfig.ruby names it, for MSpec's
  #   RUBY_EXE;
  # - +configuration+, the device's own files of MSpec configuration, which
  #   a launch loads after ruby/spec's default.mspec (mspec-run -B), as
  #   the app sees them;
  # - +temporary(directory)+, MSpec's temporary folder for +directory+;
  # - +launch(seconds)+, which runs the app once and returns Ruby's exit
  #   status, or nil when the app didn't finish within +seconds+,
  #   ended without writing one, or was never started;
  # - +extension+, on a Simulator, the path in the app of a gem's C extension;
  # - +log+, what the device found of how the app's last launch ended,
  #   beginning with where it came from, or nil.
  module Phone
    # The longest one example may take, in seconds, before MSpec ends the
    # launch and names the example on standard error (mspec-run
    # --timeout), so that an example that never ends is reported as
    # itself rather than as a launch that never finished.
    EXAMPLE_SECONDS = 300

    # The longest one launch may take, in seconds.
    LAUNCH_SECONDS = 1800

    # The lines of the app's output a failed launch's report gives.
    OUTPUT_LINES = 40

    # mspec-run's arguments for +directory+ on a phone, with the results
    # written to +output+: the desktop's, a -B for each file of the
    # device's +configuration+ and then for every check's, from ruby/spec's
    # folder, and the example timeout.
    def self.arguments(directory, output, configuration)
      [
        *RubySpec.arguments(directory, output),
        *[*configuration, File.join("..", File.basename(RESULTS))].flat_map { |file| ["-B", file] },
        "--timeout",
        EXAMPLE_SECONDS.to_s,
      ]
    end

    # Runs every directory of ruby/spec in the app on +device+, and
    # returns each directory's Result.
    def self.run(device)
      DIRECTORIES.map { |directory| run_directory(device, directory) }
    end

    # The Result of one launch of the app on +device+ that runs
    # +directory+.
    def self.run_directory(device, directory)
      output = File.join(device.folder, "#{directory}.yml")
      environment = RubySpec.environment(device.ruby, device.temporary(directory))
      device.write("environment", environment.map { |name, value| "#{name}=#{value}\n" }.join)
      device.write("arguments", ["-C", device.specs, *arguments(directory, output, device.configuration)].map { |word| "#{word}\n" }.join)
      status = device.launch(LAUNCH_SECONDS)
      begin
        Result.parse(directory, device.read("#{directory}.yml"))
      rescue Error => e
        log = device.log
        Result.unreadable(directory, Error.new("#{e.message}; #{ended(status, LAUNCH_SECONDS)}, and its output ended:\n#{tail(device.read('output.txt'))}#{log && "\n#{log}"}"))
      end
    end

    # How the launch that had +seconds+, whose Ruby exited with +status+,
    # ended.
    def self.ended(status, seconds)
      status ? "the app's Ruby exited with #{status}" : "the app ended without an exit status, or didn't finish within #{seconds} seconds"
    end

    # The last lines of +output+, or a word that there was none. Ruby's
    # report of a crash ([BUG]) ends with the process's map of memory,
    # which says nothing of the crash, so the lines before it are given.
    def self.tail(output)
      text = output.to_s.split(/^-- Other runtime information/).first.to_s
      text.empty? ? "(nothing)" : text.lines.last(OUTPUT_LINES).join
    end

    # The longest one launch of a script of the check's may take, in
    # seconds.
    SCRIPT_SECONDS = 300

    # What the app runs to check its Integers, given what
    # Integer::GMP_VERSION should hold, or "none": the app's Ruby, and on
    # Android, which lets an app start a program, the ruby's program, name
    # that version; and its arithmetic on Integers of 30 to 10,000 64-bit
    # words, which Ruby hands to GMP above some 20 words, is right. GMP's
    # own tests can't run where a phone's GMP is built, and ruby/spec's
    # Integers are too small to reach it. Each product, quotient, and
    # string of digits is checked by its remainder with a number that
    # fits in one word, which Ruby computes without GMP.
    INTEGERS_SCRIPT = <<~'RUBY'
      version = "print defined?(Integer::GMP_VERSION) ? Integer::GMP_VERSION : 'none'"
      started = RUBY_PLATFORM.include?("darwin") ? [] : [IO.popen([RbConfig.ruby, "-e", version], &:read)]
      found = [defined?(Integer::GMP_VERSION) ? Integer::GMP_VERSION : "none", *started]
      abort "Integer::GMP_VERSION is #{found.join(' and ')}, not #{ARGV.first}" unless found.uniq == ARGV

      small = (1 << 31) - 1
      random = Random.new(6)
      [30, 100, 1_000, 10_000].each do |words|
        a, b = [words, words / 2].map { |size| random.rand(1 << (64 * size)) | (1 << (64 * size)) }
        rest = b / 3
        sum = (a * b) + rest
        digits = a.to_s
        right = {
          "a product" => sum % small == (((a % small) * (b % small)) + (rest % small)) % small,
          "a quotient" => sum.divmod(b) == [a, rest],
          "a string of digits" => digits.each_byte.inject(0) { |remainder, byte| ((remainder * 10) + byte - 48) % small } == a % small,
          "an Integer from a string" => Integer(digits, 10) == a,
        }
        wrong = right.reject { |_, holds| holds }.keys
        abort "#{wrong.join(' and ')} of #{words} words is wrong" unless wrong.empty?
      end
      puts "Integer::GMP_VERSION is #{found.first}, and arithmetic on Integers of up to 10,000 words is right"
    RUBY

    # Raises unless the app's OpenSSL on +device+, a device of +platform+,
    # takes its CA certificates in the order every ruby's does
    # (RubyBuilder::CaOrder), with one launch of the app for each of the
    # order's runs, and says on +out+ what each found. The ruby's own file is its libexec/cert.pem; on Android the
    # ruby looks at the computer's files first, and on iOS and visionOS at none of
    # them, since an app there can't read them and an app in the
    # Simulator reads the Mac's.
    def self.check_ca_order(platform, device, out: $stdout)
      order = RubyBuilder::CaOrder.new(File.join(device.folder, "ca-order"), script: File.join(device.folder, "ca-order.rb"))
      device.write("ca-order.rb", RubyBuilder::CaOrder::SCRIPT)
      bundle = File.join(File.dirname(File.dirname(device.ruby)), "libexec", "cert.pem")
      RubyBuilder::CaOrder::KINDS.each do |kind|
        env, arguments = order.launch(kind, bundle:, computer: !RubyBuilder::Mobile::APPLE.include?(platform))
        run_script(device, arguments, env:, failure: "OpenSSL takes its CA certificates out of order", out:)
      end
    end

    # Raises unless the app's Ruby on +device+, a device of +platform+,
    # uses GMP where its ruby, or with +opt_in+ its opt-in ruby, holds it,
    # of the version that +sources+ pin, and only there, and unless its
    # arithmetic on large Integers is right (INTEGERS_SCRIPT), and says on
    # +out+ what it found.
    def self.check_integers(platform, device, sources, opt_in:, out: $stdout)
      device.write("integers.rb", INTEGERS_SCRIPT)
      version = RubyBuilder::Gmp.version(sources, held: RubyBuilder::Gmp.held?(platform, opt_in:))
      run_script(device, [File.join(device.folder, "integers.rb"), version], failure: "Ruby fails the check of its Integers", out:)
    end

    # Prints the hash of each object whose hash ruby/spec's examples of
    # CVE-2011-4815 compare with a second Ruby's.
    HASHES_SCRIPT = <<~RUBY
      objects = [Object.new, 14, 10**29, 3.14, Rational(1, 2), Complex(1, 2), "abc", :a, [1, 2, 3], { a: 1, b: 2, c: 3 }]
      puts objects.map { |object| "\#{object.class}:\#{object.hash}" }.join(" ")
    RUBY

    # Raises unless the hashes of the app's Ruby on +device+ differ from one
    # launch to the next, so that nobody who learns them once can choose
    # keys that collide, and says so on +out+. ruby/spec's own examples of it
    # (security/cve_2011_4815_spec.rb) start a second Ruby, which no app on
    # an iPhone can do.
    def self.check_hashes(device, out: $stdout)
      device.write("hashes.rb", HASHES_SCRIPT)
      first, second = Array.new(2) do
        run_script(device, [File.join(device.folder, "hashes.rb")], failure: "Ruby can't print its hashes", out: StringIO.new)
        device.read("output.txt").split
      end
      same = first & second
      raise Error, "#{device.name}'s Ruby gives the same hash in two launches: #{same.join(', ')}" unless same.empty?

      out.puts "#{device.name}: #{first.size} objects have other hashes in a second launch"
    end

    # What the app runs to call a gem's C extension (app_extension.c), given
    # the path to require it from. A thread of Ruby's writes what the
    # extension waits for, once Ruby says that the caller sleeps, which it
    # can do only while the extension has let go of Ruby's lock on its VM;
    # an extension that keeps the lock waits until the launch runs out of
    # time. The Ruby of a Ractor moves a thread from one native thread to
    # another, until the extension locks it to one.
    EXTENSION_SCRIPT = <<~'RUBY'
      Warning[:experimental] = false
      require ARGV.fetch(0)

      reader, writer = IO.pipe
      caller = Thread.current
      thread = Thread.new do
        Thread.pass until caller.status == "sleep"
        writer.write("x")
      end
      read = AppExtension.wait_for_byte(reader.fileno)
      thread.join
      abort "an extension read #{read} bytes without Ruby's lock, not 1" unless read == 1

      kept, locked_again = Ractor.new do
        AppExtension.lock_native_thread
        first = AppExtension.native_thread
        others = Array.new(4) { Thread.new { 20.times { sleep 0.001 } } }
        found = Array.new(20) do
          sleep 0.001
          AppExtension.native_thread
        end
        others.each(&:join)
        [found.uniq == [first], AppExtension.lock_native_thread]
      end.value
      abort "a Ractor's thread left the native thread that an extension locked it to" unless kept
      abort "a Ractor's thread that an extension locked to a native thread wasn't" if locked_again
      puts "a gem's extension loads, waits without Ruby's lock, and keeps a Ractor's thread on one native thread"
    RUBY

    # Raises unless the gem's C extension in the app on +device+ loads and
    # works (EXTENSION_SCRIPT), and says on +out+ that it does.
    def self.check_extension(device, out: $stdout)
      device.write("extension.rb", EXTENSION_SCRIPT)
      run_script(device, [File.join(device.folder, "extension.rb"), device.extension], failure: "Ruby can't use a gem's C extension", out:)
    end

    # The MethodList of the app's Ruby on +device+.
    def self.method_list(device)
      device.write("list_methods.rb", File.read(LIST_METHODS))
      run_script(device, [File.join(device.folder, "list_methods.rb")], failure: "Ruby can't list its methods", out: StringIO.new)
      MethodList.parse(device.read("output.txt"))
    end

    # Launches the app on +device+ once with Ruby's +arguments+, a script's
    # path first, and the variables of +env+, and says on +out+ the last
    # line it wrote. Raises, saying +failure+ of the device, unless it exits
    # with 0.
    def self.run_script(device, arguments, failure:, env: {}, out: $stdout)
      device.write("environment", env.compact.map { |name, value| "#{name}=#{value}\n" }.join)
      device.write("arguments", arguments.map { |word| "#{word}\n" }.join)
      status = device.launch(SCRIPT_SECONDS)
      output = device.read("output.txt")
      unless status&.zero?
        log = device.log
        raise Error, "#{device.name}'s #{failure}: #{ended(status, SCRIPT_SECONDS)}, and its output ended:\n#{tail(output)}#{log && "\n#{log}"}"
      end

      out.puts "#{device.name}: #{output.to_s.lines.last}"
    end

    # The phones whose rubies run only in an app, and the devices that
    # run them.
    PLATFORMS = %w[ios visionos android].freeze

    # Checks +platform+'s ruby, or with +opt_in+ its opt-in ruby, which
    # the build of the checkout at +root+ left in tmp/ruby, on +device+,
    # in the folder +work+, with Ruby's tarball from +downloads+, and
    # returns what ruby/spec found, a Run that has the device's name.
    # Says on +out+ what the checks before ruby/spec found. The device is
    # closed however the run ends.
    def self.check(platform, device:, root:, work:, downloads: DownloadCache.new, opt_in: false, out: $stdout)
      sources = YAML.safe_load_file(File.join(root, "inputs", "sources.yml"))
      FileUtils.rm_rf(work)
      ruby = RubySpec.unpack(platform, sources, root:, work:, opt_in:)
      specs = File.dirname(RubySpec.unpack_specs(sources.fetch("ruby"), work:, downloads:))
      FileUtils.cp(RESULTS, specs)
      begin
        device.open(ruby, specs, version: sources.fetch("ruby").fetch("version")[/\A\d+\.\d+\.\d+/])
        check_ca_order(platform, device, out:)
        check_integers(platform, device, sources, opt_in:, out:)
        if RubyBuilder::Mobile::APPLE.include?(platform)
          check_hashes(device, out:)
          check_extension(device, out:)
        end
        Run.new(name: device.name, flags: [], method_list: method_list(device), results: run(device), listed: LISTED.fetch(platform))
      ensure
        device.close
      end
    end

    # The devices that run +platform+'s ruby, as inputs/phones.yml under
    # +root+ pins them, working in +work+, with commands run by +shell+:
    # the Simulator of each system that an iOS or visionOS ruby has slices
    # for, named for the system too where it isn't the platform's, whose
    # list of exceptions judges it; and for Android an emulator of each pinned image, the oldest API level first,
    # each in a folder of its own. On a Mac whose Xcode lacks a pinned
    # Simulator runtime, a person names another in +env+'s
    # OUTFIT_IOS_RUNTIME or OUTFIT_VISIONOS_RUNTIME. A Simulator answers
    # macOS's prompts for the app only when +env+ sets CI to something: on
    # a person's Mac, the person at it answers. +ruby+ is the phone's
    # (RubyBuilder::Mobile::Platform).
    def self.devices(platform, root:, work:, shell: Shell.new, env: ENV, ruby: RubyBuilder.platform(platform))
      phones = YAML.safe_load_file(File.join(root, "inputs", "phones.yml"))
      if RubyBuilder::Mobile::APPLE.include?(platform)
        ruby.targets.select(&:simulator?).map do |target|
          system = target.system.name
          pins = phones.fetch(system.downcase)
          name = (system.downcase == platform) ? platform : "#{platform} (#{system})"
          Simulator.new(name:, target:, shell:, work: File.join(work, target.slice), runtime: env.fetch("OUTFIT_#{system.upcase}_RUNTIME") { pins.fetch("runtime") },
            device: pins.fetch("device"), answer_prompts: !env.fetch("CI", "").empty?)
        end
      else
        pins = phones.fetch(platform)
        builder = RubyBuilder.new(platform: ruby)
        pins.fetch("images").map do |image|
          Emulator.new(shell:, builder:, work: File.join(work, "api-#{image.fetch('api')}"), pins:, image:)
        end
      end
    end
  end
end

require_relative "../ruby_builder"
require_relative "shell"
require_relative "c_api"
require_relative "simulator"
require_relative "emulator"
