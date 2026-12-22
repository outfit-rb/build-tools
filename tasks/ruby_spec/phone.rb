# frozen_string_literal: true

module RubySpec
  # All of ruby/spec on a phone's ruby, which runs only inside a program
  # that embeds it: in an app (app.c) on the iOS Simulator (Simulator) or
  # on Android's emulator (Emulator), each a device. MSpec runs each
  # directory in a launch of its own, as a desktop's bin/ruby runs each
  # in a process of its own, with the same arguments and the same YAML
  # results, which the device hands back for Result.parse; so the phones'
  # failures are judged by their lists in RubySpec::FAILING, as every other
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
  # - +configuration+, the files of MSpec configuration a launch loads
  #   after ruby/spec's default.mspec (mspec-run -B), as the app sees them;
  # - +temporary(directory)+, MSpec's temporary folder for +directory+;
  # - +launch(seconds)+, which runs the app once and returns Ruby's exit
  #   status, or nil when the app didn't finish within +seconds+, or
  #   ended without writing one;
  # - +log+, what the device found of how the app's last launch ended,
  #   beginning with where it came from, or nil.
  module Phone
    # What a phone leaves out of ruby/spec, which no app there can run:
    # +files+, spec files and folders relative to ruby/spec's folder, a
    # whole directory among them, and the examples whose descriptions hold
    # one of +examples+ (mspec-run -E), for +reason+.
    LeftOut = Data.define(:reason, :files, :examples)

    # What each phone leaves out, and why: what ends the app's process,
    # which would take every later example of its directory with it.
    LEFT_OUT = {
      "ios" => [
        LeftOut.new(
          reason: "each starts a program of the system's (sw_vers, or id) as it loads or before its examples, which fails " \
            "in the app as each example that starts one does (PhoneFailures::IOS_PROGRAM), and MSpec names that failure by " \
            "the file's path, which differs from one simulator to the next",
          files: %w[
            core/process/daemon_spec.rb
            library/etc/getgrgid_spec.rb
            library/etc/getpwuid_spec.rb
            library/etc/struct_group_spec.rb
            library/etc/struct_passwd_spec.rb
          ],
          examples: [],
        ),
        LeftOut.new(
          reason: "requires expect, which the iOS ruby leaves out with pty, whose C file needs the fork that the iOS ruby is " \
            "built without, and MSpec names that failure by the file's path, which differs from one simulator to the next",
          files: %w[library/expect/expect_spec.rb],
          examples: [],
        ),
      ],
      "android" => [],
    }.freeze

    # The longest one example may take, in seconds, before MSpec ends the
    # launch and names the example on standard error (mspec-run
    # --timeout), so that an example that never ends is reported as
    # itself rather than as a launch that never finished.
    EXAMPLE_SECONDS = 300

    # The longest one launch may take, in seconds.
    LAUNCH_SECONDS = 1800

    # The lines of the app's output a failed launch's report gives.
    OUTPUT_LINES = 40

    # mspec-run's arguments for +directory+ on a phone that leaves out
    # +left_out+, with the results written to +output+: the desktop's, a
    # -B for each file of +configuration+, the example timeout, an -E for
    # each example left out, and a ^ for each file of the directory left
    # out, which MSpec subtracts from the directory's files
    # (MSpecScript#files).
    def self.arguments(directory, output, left_out, configuration = [])
      files = left_out.flat_map(&:files).select { |file| file.start_with?("#{directory}/") }
      [
        *RubySpec.arguments(directory, output),
        *configuration.flat_map { |file| ["-B", file] },
        "--timeout",
        EXAMPLE_SECONDS.to_s,
        *left_out.flat_map(&:examples).flat_map { |example| ["-E", example] },
        *files.map { |file| "^#{file}" },
      ]
    end

    # Whether +left_out+ leaves out the whole of +directory+, which then
    # doesn't run: MSpec refuses a run with no files.
    def self.whole?(directory, left_out)
      left_out.any? { |each| each.files.include?(directory) }
    end

    # Runs every directory of ruby/spec in the app on +device+, leaving
    # out +left_out+, and returns each directory's Result.
    def self.run(device, left_out)
      DIRECTORIES.map { |directory| run_directory(device, directory, left_out) }
    end

    # The Result of one launch of the app on +device+ that runs
    # +directory+, or of none where +left_out+ leaves it all out.
    def self.run_directory(device, directory, left_out)
      return Result.new(directory:, files: 0, examples: 0, failures: 0, errors: 0, failed: [], messages: {}) if whole?(directory, left_out)

      output = File.join(device.folder, "#{directory}.yml")
      environment = RubySpec.environment(device.ruby, device.temporary(directory))
      device.write("environment", environment.map { |name, value| "#{name}=#{value}\n" }.join)
      device.write("arguments", ["-C", device.specs, *arguments(directory, output, left_out, device.configuration)].map { |word| "#{word}\n" }.join)
      status = device.launch(LAUNCH_SECONDS)
      begin
        Result.parse(directory, device.read("#{directory}.yml"))
      rescue Error => e
        log = device.log
        Result.unreadable(directory, Error.new("#{e.message}; #{ended(status)}, and its output ended:\n#{tail(device.read('output.txt'))}#{log && "\n#{log}"}"))
      end
    end

    # How the launch whose Ruby exited with +status+ ended.
    def self.ended(status)
      status ? "the app's Ruby exited with #{status}" : "the app ended without an exit status, or didn't finish within #{LAUNCH_SECONDS} seconds"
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
    # ruby looks at the computer's files first, and on iOS at none of them,
    # since an app on an iPhone can't read them and an app in the
    # Simulator reads the Mac's.
    def self.check_ca_order(platform, device, out: $stdout)
      order = RubyBuilder::CaOrder.new(File.join(device.folder, "ca-order"), script: File.join(device.folder, "ca-order.rb"))
      device.write("ca-order.rb", RubyBuilder::CaOrder::SCRIPT)
      bundle = File.join(File.dirname(File.dirname(device.ruby)), "libexec", "cert.pem")
      RubyBuilder::CaOrder::KINDS.each do |kind|
        env, arguments = order.launch(kind, bundle:, computer: platform != "ios")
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

    # Launches the app on +device+ once with Ruby's +arguments+, a script's
    # path first, and the variables of +env+, and says on +out+ the last
    # line it wrote. Raises, saying +failure+ of the device, unless it exits
    # with 0.
    def self.run_script(device, arguments, failure:, env: {}, out: $stdout)
      device.write("environment", env.compact.map { |name, value| "#{name}=#{value}\n" }.join)
      device.write("arguments", arguments.map { |word| "#{word}\n" }.join)
      status = device.launch(SCRIPT_SECONDS)
      output = device.read("output.txt")
      raise Error, "#{device.name}'s #{failure}: #{ended(status)}, and its output ended:\n#{tail(output)}" unless status&.zero?

      out.puts "#{device.name}: #{output.to_s.lines.last}"
    end

    # The phones whose rubies run only in an app, and the devices that
    # run them.
    PLATFORMS = %w[ios android].freeze

    # Checks +platform+'s ruby, or with +opt_in+ its opt-in ruby, which
    # the build of the checkout at +root+ left in tmp/ruby, on +device+,
    # in the folder +work+, with Ruby's tarball from +downloads+: says on
    # +out+ what the phone leaves out and what ruby/spec found, judged by
    # +listed+, the examples the platform's ruby may fail
    # (RubySpec.report, which names the device, and adds what is out of
    # date in the list to +record+), and returns the exit status. The device is closed however the run ends.
    def self.check(platform, device:, root:, work:, record:, downloads: DownloadCache.new, opt_in: false, listed: FAILING.fetch(platform), out: $stdout)
      sources = YAML.safe_load_file(File.join(root, "inputs", "sources.yml"))
      FileUtils.rm_rf(work)
      ruby = RubySpec.unpack(platform, sources, root:, work:, opt_in:)
      specs = File.dirname(RubySpec.unpack_specs(sources.fetch("ruby"), work:, downloads:))
      left_out = LEFT_OUT.fetch(platform)
      results = begin
        device.open(ruby, specs, version: sources.fetch("ruby").fetch("version")[/\A\d+\.\d+\.\d+/])
        check_ca_order(platform, device, out:)
        check_integers(platform, device, sources, opt_in:, out:)
        run(device, left_out)
      ensure
        device.close
      end
      report_left_out(platform, left_out, out:)
      RubySpec.report(device.name, results, listed, record:, out:)
    end

    # The devices that run +platform+'s ruby, as inputs/phones.yml under
    # +root+ pins them, working in +work+, with commands run by +shell+:
    # the iOS Simulator, and for Android an emulator of each pinned
    # image, the oldest API level first, each in a folder of its own. A
    # Mac whose Xcode lacks the pinned iOS Simulator runtime names another
    # in +env+'s OUTFIT_IOS_RUNTIME. The iOS Simulator answers macOS's
    # prompts for the app only when +env+ sets CI to something: on a
    # person's Mac, the person at it answers.
    def self.devices(platform, root:, work:, shell: Shell.new, env: ENV)
      pins = YAML.safe_load_file(File.join(root, "inputs", "phones.yml")).fetch(platform)
      if platform == "ios"
        simulator = Simulator.new(shell:, work:, runtime: env.fetch("OUTFIT_IOS_RUNTIME") { pins.fetch("runtime") }, device: pins.fetch("device"),
          answer_prompts: !env.fetch("CI", "").empty?)
        [simulator]
      else
        builder = RubyBuilder.new(platform: RubyBuilder.platform(platform))
        pins.fetch("images").map do |image|
          Emulator.new(shell:, builder:, work: File.join(work, "api-#{image.fetch('api')}"), pins:, image:)
        end
      end
    end

    # Says on +out+ what +left_out+ leaves out on +platform+, and why.
    def self.report_left_out(platform, left_out, out: $stdout)
      left_out.each do |each|
        out.puts "left out on #{platform}: #{[*each.files, *each.examples].join(', ')}"
        out.puts "  since #{each.reason}"
      end
    end
  end
end

require_relative "../ruby_builder"
require_relative "shell"
require_relative "c_api"
require_relative "simulator"
require_relative "emulator"
