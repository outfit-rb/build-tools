# frozen_string_literal: true

module RubySpec
  # All of ruby/spec on a phone's ruby, which runs only inside a program
  # that embeds it: in an app (app.c) on the iOS Simulator (Simulator) or
  # on Android's emulator (Emulator), each a device. MSpec runs each
  # directory in a launch of its own, as a desktop's bin/ruby runs each
  # in a process of its own, with the same arguments and the same YAML
  # results, which the device hands back for Result.parse; so the phones'
  # failures are judged by RubySpec::FAILING, as every other platform's
  # are.
  #
  # A device puts the app's files where the app reads them, and answers:
  #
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

    # What each phone leaves out, and why: what ends the app's process, or
    # keeps its launch from finishing within LAUNCH_SECONDS, either of
    # which would take every result of its directory with it.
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
          reason: "each looks up the host name of a loopback address (getnameinfo without NI_NUMERICHOST). In some runs on " \
            "GitHub's macOS runners, every such lookup in the Simulator took 35 seconds, in one launch and each launch after " \
            "it, while the Mac answered the same lookup in under a second: the app's thread waited in libsystem_info's " \
            "mdns_hostbyaddr, then got \"localhost\". These examples then took up to 140 seconds each, some 4,500 seconds in " \
            "all, so MSpec's --timeout ended none of them, and library didn't finish within LAUNCH_SECONDS " \
            "(outfit-rb/build-tools#76)",
          files: [],
          examples: [
            "Addrinfo#getnameinfo using an IP Addrinfo using IPv4 accepts flags as an Integer as the first argument",
            "Addrinfo#getnameinfo using an IP Addrinfo using IPv4 returns the node and service names",
            "Addrinfo#getnameinfo using an IP Addrinfo using IPv6 accepts flags as an Integer as the first argument",
            "Addrinfo#getnameinfo using an IP Addrinfo using IPv6 returns the node and service names",
            "BasicSocket.do_not_reverse_lookup looks for hostnames when set to false",
            "Socket::IPSocket#addr returns an array with the socket's information",
            "Socket::IPSocket#addr using IPv4 with do_not_reverse_lookup disabled on socket level returns an Array containing address information",
            "Socket::IPSocket#addr using IPv4 with reverse lookups using :cats as the argument raises ArgumentError",
            "Socket::IPSocket#addr using IPv4 with reverse lookups using :hostname as the argument returns an Array containing address information",
            "Socket::IPSocket#addr using IPv4 with reverse lookups using true as the argument returns an Array containing address information",
            "Socket::IPSocket#addr using IPv6 with do_not_reverse_lookup disabled on socket level returns an Array containing address information",
            "Socket::IPSocket#addr using IPv6 with reverse lookups using :cats as the argument raises ArgumentError",
            "Socket::IPSocket#addr using IPv6 with reverse lookups using :hostname as the argument returns an Array containing address information",
            "Socket::IPSocket#addr using IPv6 with reverse lookups using true as the argument returns an Array containing address information",
            "Socket::IPSocket#peeraddr returns an array of information on the peer",
            "Socket::IPSocket#peeraddr using IPv4 with do_not_reverse_lookup disabled on socket level returns an Array containing address information",
            "Socket::IPSocket#peeraddr using IPv4 with reverse lookups using :cats as the argument raises ArgumentError",
            "Socket::IPSocket#peeraddr using IPv4 with reverse lookups using :hostname as the argument returns an Array containing address information",
            "Socket::IPSocket#peeraddr using IPv4 with reverse lookups using true as the argument returns an Array containing address information",
            "Socket::IPSocket#peeraddr using IPv6 with do_not_reverse_lookup disabled on socket level returns an Array containing address information",
            "Socket::IPSocket#peeraddr using IPv6 with reverse lookups using :cats as the argument raises ArgumentError",
            "Socket::IPSocket#peeraddr using IPv6 with reverse lookups using :hostname as the argument returns an Array containing address information",
            "Socket::IPSocket#peeraddr using IPv6 with reverse lookups using true as the argument returns an Array containing address information",
            "Socket::IPSocket#recvfrom using IPv4 using reverse lookups includes the hostname in the address Array",
            "Socket::IPSocket#recvfrom using IPv6 using reverse lookups includes the hostname in the address Array",
            "Socket.getaddrinfo with global reverse lookups returns an address honoring the global lookup option",
            "Socket.getaddrinfo without global reverse lookups performs a reverse lookup when the reverse_lookup argument is :hostname",
            "Socket.getaddrinfo without global reverse lookups performs a reverse lookup when the reverse_lookup argument is true",
            "Socket.getnameinfo gets a 3-element array and resolves the service",
            "Socket.getnameinfo gets a 4-element array and resolves the service",
            "Socket.getnameinfo gets the name information and resolve the host",
            "Socket.getnameinfo gets the name information and resolves the service",
            "Socket.getnameinfo using a String as the first argument without custom flags returns an Array containing the hostname and service name",
            "Socket.getnameinfo using IPv4 using a 3 element Array as the first argument raises ArgumentError when using an invalid Array",
            "Socket.getnameinfo using IPv4 using a 3 element Array as the first argument using NI_NUMERICHOST as the flag returns an Array containing the numeric hostname and service name",
            "Socket.getnameinfo using IPv4 using a 4 element Array as the first argument using NI_NUMERICHOST as the flag returns an Array containing the numeric hostname and service name",
            "Socket.getnameinfo using IPv4 using a 4 element Array as the first argument without custom flags returns an Array containing the hostname and service name",
            "Socket.getnameinfo using IPv4 using a 4 element Array as the first argument without custom flags uses the 3rd value as the hostname if the 4th is not present",
            "Socket.getnameinfo using IPv6 using a 3 element Array as the first argument raises ArgumentError when using an invalid Array",
            "Socket.getnameinfo using IPv6 using a 3 element Array as the first argument using NI_NUMERICHOST as the flag returns an Array containing the numeric hostname and service name",
            "Socket.getnameinfo using IPv6 using a 4 element Array as the first argument using NI_NUMERICHOST as the flag returns an Array containing the numeric hostname and service name",
            "Socket.getnameinfo using IPv6 using a 4 element Array as the first argument without custom flags returns an Array containing the hostname and service name",
            "Socket.getnameinfo using IPv6 using a 4 element Array as the first argument without custom flags uses the 3rd value as the hostname if the 4th is not present",
          ],
        ),
      ],
      "android" => [
        LeftOut.new(
          reason: "bionic's fdsan ends an app's process when fdopendir takes a descriptor that another DIR owns, as " \
            "Dir.for_fd does with a Dir's own descriptor, where Linux lets two Dirs share it: the app's process ended " \
            "with \"fdsan: failed to exchange ownership of file descriptor: fd 118 is owned by DIR*\", from fdopendir, on " \
            "the emulator's Android 17",
          files: [],
          examples: [
            "Dir.for_fd returns a new Dir object representing the directory specified by the given integer directory file descriptor",
            "Dir.for_fd returns a new Dir object without associated path",
            "Dir.for_fd calls #to_int to convert a value to an Integer",
            "Dir#close raises an error if the file descriptor is closed with another Dir instance",
          ],
        ),
      ],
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

    # The longest one launch of RubyBuilder::CaOrder::SCRIPT may take, in
    # seconds.
    CA_ORDER_SECONDS = 300

    # Raises unless the app's OpenSSL on +device+ takes its CA certificates
    # in the order every ruby's does (RubyBuilder::CaOrder), with one launch
    # of the app for each of the order's runs, and says on +out+ what each
    # found. The ruby's own file is its libexec/cert.pem; on Android the
    # ruby looks at the computer's files first, and on iOS at none of them,
    # since an app on an iPhone can't read them and an app in the
    # Simulator reads the Mac's.
    def self.check_ca_order(platform, device, out: $stdout)
      order = RubyBuilder::CaOrder.new(File.join(device.folder, "ca-order"), script: File.join(device.folder, "ca-order.rb"))
      device.write("ca-order.rb", RubyBuilder::CaOrder::SCRIPT)
      bundle = File.join(File.dirname(File.dirname(device.ruby)), "libexec", "cert.pem")
      RubyBuilder::CaOrder::KINDS.each do |kind|
        env, arguments = order.launch(kind, bundle:, computer: platform != "ios")
        device.write("environment", env.compact.map { |name, value| "#{name}=#{value}\n" }.join)
        device.write("arguments", arguments.map { |word| "#{word}\n" }.join)
        status = device.launch(CA_ORDER_SECONDS)
        output = device.read("output.txt")
        raise Error, "#{platform}'s OpenSSL takes its CA certificates out of order: #{ended(status)}, and its output ended:\n#{tail(output)}" unless status&.zero?

        out.puts "#{platform}: #{output.to_s.lines.last}"
      end
    end

    # The phones whose rubies run only in an app, and the devices that
    # run them.
    PLATFORMS = %w[ios android].freeze

    # Checks +platform+'s ruby, or with +opt_in+ its opt-in ruby, which
    # the build of the checkout at +root+ left in tmp/ruby, on +device+,
    # in the folder +work+, with Ruby's tarball from +downloads+: says on
    # +out+ what the phone leaves out and what ruby/spec found
    # (RubySpec.report), and returns the exit status. The device is
    # closed however the run ends.
    def self.check(platform, device:, root:, work:, downloads: DownloadCache.new, opt_in: false, out: $stdout)
      sources = YAML.safe_load_file(File.join(root, "inputs", "sources.yml"))
      FileUtils.rm_rf(work)
      ruby = RubySpec.unpack(platform, sources, root:, work:, opt_in:)
      specs = File.dirname(RubySpec.unpack_specs(sources.fetch("ruby"), work:, downloads:))
      left_out = LEFT_OUT.fetch(platform)
      results = begin
        device.open(ruby, specs, version: sources.fetch("ruby").fetch("version")[/\A\d+\.\d+\.\d+/])
        check_ca_order(platform, device, out:)
        run(device, left_out)
      ensure
        device.close
      end
      report_left_out(platform, left_out, out:)
      RubySpec.report(platform, results, FAILING.fetch(platform, {}), out:)
    end

    # The device that runs +platform+'s ruby, as inputs/phones.yml under
    # +root+ pins it, working in +work+, with commands run by +shell+. A
    # Mac whose Xcode lacks the pinned iOS Simulator runtime names another
    # in +env+'s OUTFIT_IOS_RUNTIME.
    def self.device(platform, root:, work:, shell: Shell.new, env: ENV)
      pins = YAML.safe_load_file(File.join(root, "inputs", "phones.yml")).fetch(platform)
      if platform == "ios"
        Simulator.new(shell:, work:, runtime: env.fetch("OUTFIT_IOS_RUNTIME") { pins.fetch("runtime") }, device: pins.fetch("device"))
      else
        Emulator.new(shell:, builder: RubyBuilder.new(platform: RubyBuilder.platform(platform)), work:, pins:)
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
