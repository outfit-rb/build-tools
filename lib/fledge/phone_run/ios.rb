# frozen_string_literal: true

require "json"
require "open3"
require_relative "../command"
require_relative "../error"

module Fledge
  class PhoneRun
    # An iOS app on the booted Simulator, for Fledge::PhoneRun: Xcode's
    # +xcodebuild+ builds the project fledge ios project wrote, for the
    # Simulator, unsigned, and +simctl+ installs and launches the app and
    # reads its unified log, as the mobile parity check does
    # (tasks/mobile_parity/ios.rb).
    #
    # The app's lines are those its process logged under its identifier,
    # the subsystem the host logs under: the runtime's, in the category
    # +ruby+, standard error's as errors, and the host's own, in the
    # category +app+, among them the line with the program's status
    # (lib/fledge/templates/ios/Host/main.m; runtime/mobile/apple.c). So a
    # line the program prints can never be taken for the host's.
    class IOS
      # What a person runs to get Xcode's tools.
      INSTALL = "Install Xcode from the App Store, and run it once."

      # The Simulator's processes are this Mac's, so whether the app runs
      # is asked of this Mac, by default with kill(0).
      ALIVE = lambda do |pid|
        Process.kill(0, pid)
        true
      rescue Errno::EPERM
        true
      rescue Errno::ESRCH
        false
      end

      # Runs <tt>xcrun simctl</tt> with its arguments, and returns what it
      # printed, as Fledge::Command does.
      SIMCTL = -> (*arguments) { Command.run("xcrun", "simctl", *arguments, install: INSTALL) }

      # Waits a number of seconds.
      SLEEPER = -> (seconds) { sleep(seconds) }

      # What simctl prints when SpringBoard denied its request to launch
      # an app (FBSOpenApplicationServiceErrorDomain's code 1).
      DENIED = /domain=FBSOpenApplicationServiceErrorDomain, code=1\b/

      # The seconds a launch SpringBoard denied waits for the app's
      # process to show in the log.
      DENIED_WAIT = 30

      # Builds the Xcode project +project+ wrote for the app named +name+
      # for the Simulator, unsigned, into the project's own DerivedData,
      # and returns the built app's path. Raises Fledge::Error when
      # xcodebuild fails, with what it printed.
      def self.build(project, name)
        derived = File.join(project, "DerivedData")
        Command.run("xcodebuild", "-project", File.join(project, "#{name}.xcodeproj"), "-scheme", name, "-configuration", "Debug",
          "-sdk", "iphonesimulator", "-derivedDataPath", derived, "build", "CODE_SIGNING_ALLOWED=NO", install: INSTALL)
        File.join(derived, "Build", "Products", "Debug-iphonesimulator", "#{name}.app")
      end

      # The one booted Simulator's UDID, from what <tt>simctl list devices
      # booted -j</tt> printed, +listed+. Raises Fledge::Error when none is
      # booted, or several are, since nothing then says which to run on.
      def self.booted(listed)
        devices = JSON.parse(listed).fetch("devices").values.flatten.select { |device| device["state"] == "Booted" }
        raise Error, "No Simulator is booted. Boot one, such as with open -a Simulator, then run fledge ios run again." if devices.empty?

        if devices.size > 1
          raise Error, "#{devices.size} Simulators are booted (#{devices.map { |device| device.fetch('name') }.join(', ')}): " \
            "shut down all but the one to test on, with xcrun simctl shutdown UDID."
        end

        devices.first.fetch("udid")
      end

      # The lines the process +pid+ logged in +ndjson+, what <tt>log show
      # --style ndjson</tt> printed, and the status the host logged for
      # the app named +name+, as a Fledge::PhoneRun::Logged.
      def self.read(ndjson, pid, name)
        lines = [] # : Array[Line]
        status = nil # : Integer?
        ndjson.each_line do |row|
          process, category, type, text = entry(row)
          next unless process == pid && text

          if category == "app" && (exited = PhoneRun.status(name, text))
            status = exited
          else
            lines << Line.new(text:, error: type == "Error" || category != "ruby")
          end
        end
        Logged.new(lines:, status:)
      end

      # The process that logged the last entry in +ndjson+, what <tt>log
      # show --style ndjson</tt> printed, among those that logged nothing
      # before +launched+, or +nil+ when there is none. A process with an
      # entry before the launch is an earlier run's, however its entries
      # and the launched process's reach the log.
      def self.process(ndjson, launched)
        entries = ndjson.each_line.filter_map { |row| entry(row) }
        earlier = entries.select { |_, _, _, _, stamp| before?(stamp, launched) }.map(&:first)
        (entries.map(&:first) - earlier).last
      end

      # Whether +stamp+, an entry's timestamp as log show prints it, is
      # before +time+. An entry with no timestamp log show can be read
      # by is taken as not before.
      private_class_method def self.before?(stamp, time)
        Time.new(stamp) < time
      rescue ArgumentError
        false
      end

      # The process, category, type, message, and timestamp of the entry
      # +row+ holds, or +nil+ for a row that holds none, as the lines log
      # show prints before and after its entries.
      private_class_method def self.entry(row)
        parsed = JSON.parse(row)
        return unless parsed.is_a?(Hash)

        process, category, type, text, stamp = parsed.values_at("processID", "category", "messageType", "eventMessage", "timestamp")
        [process, category.to_s, type.to_s, text, stamp.to_s] if process.is_a?(Integer) && text.is_a?(String)
      rescue JSON::ParserError
        nil
      end

      # The app's name, as its host logs it.
      attr_reader :name

      # Creates the device for the app named +name+, whose bundle
      # identifier is +identifier+, on the Simulator +udid+. +alive+ says
      # whether a process runs (default: ALIVE), +clock+ what time it is
      # (default: Time.now), +sleeper+ waits a number of seconds (default:
      # SLEEPER), and +simctl+ runs simctl (default: SIMCTL).
      def initialize(name:, identifier:, udid:, alive: ALIVE, clock: -> { Time.now }, sleeper: SLEEPER, simctl: SIMCTL)
        @name = name
        @identifier = identifier
        @udid = udid
        @alive = alive
        @clock = clock
        @sleeper = sleeper
        @simctl = simctl
        @pid = 0
        @since = ""
        @launched = Time.at(0)
      end

      # Installs the app at +bundle+ and launches it, ending a copy that
      # still runs, since Ruby starts once a process. A launch SpringBoard
      # denied follows the process the log shows instead (#denied).
      def launch(bundle)
        simctl("install", @udid, bundle)
        @launched = @clock.call
        @since = (@launched - 2).strftime("%Y-%m-%d %H:%M:%S")
        begin
          launched = simctl("launch", "--terminate-running-process", @udid, @identifier)
        rescue Error => e
          raise unless e.message.match?(DENIED)

          return @pid = denied(e.message)
        end
        @pid = Integer(launched[/: (\d+)\s*\z/, 1] || raise(Error, "simctl launch printed no process ID: #{launched}"), 10)
      end

      # What the app's process has logged since its launch.
      def logged
        IOS.read(log, @pid, @name)
      end

      # Whether the app's process still runs.
      def running?
        @alive.call(@pid)
      end

      # Ends the app, if it still runs.
      def stop
        Open3.capture2e("xcrun", "simctl", "terminate", @udid, @identifier)
      end

      # The process of a launch SpringBoard denied with +refusal+, from the
      # log: the one that began after the launch was issued, since the log
      # is read from two seconds before it, and an earlier run's process
      # may have logged in that time. The app's process may have run to its end before SpringBoard
      # answered simctl, as a program that ends at once ends it
      # (Host/main.m), and SpringBoard then denies the request though the
      # app ran; the log shows that process. Raises Fledge::Error with
      # +refusal+ when the log shows none in DENIED_WAIT seconds.
      private def denied(refusal)
        deadline = @clock.call + DENIED_WAIT
        loop do
          pid = IOS.process(log, @launched)
          return pid if pid
          raise Error, "The Simulator denied the launch of #{@name}, and it logged nothing in #{DENIED_WAIT} seconds:\n#{refusal}" if @clock.call > deadline

          @sleeper.call(1)
        end
      end

      # What the app's subsystem has logged since its launch, as <tt>log
      # show --style ndjson</tt> prints it.
      private def log
        simctl("spawn", @udid, "log", "show", "--start", @since, "--style", "ndjson", "--info", "--predicate", "subsystem == \"#{@identifier}\"")
      end

      private def simctl(*)
        @simctl.call(*)
      end
    end
  end
end
