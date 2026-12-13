# frozen_string_literal: true

require "open3"

module RubySpec
  module Phone
    # How a device starts the tools it drives (xcrun, adb, the emulator,
    # the compilers), each command an array of words, never a string for
    # a shell. Each command is echoed to +out+ first, as the builder echoes
    # its own (RubyBuilder#run). Tests give a device a recorder in its
    # place; +process+, +open3+, +clock+, and +sleeper+ are Ruby's
    # Process, Open3, a monotonic clock, and Kernel#sleep, which a test of
    # this class replaces.
    class Shell
      # Raised when a command fails or can't start.
      class Failure < StandardError; end

      def initialize(out: $stdout, process: Process, open3: Open3, clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }, sleeper: Kernel.method(:sleep))
        @out = out
        @process = process
        @open3 = open3
        @clock = clock
        @sleeper = sleeper
      end

      # Runs +command+, with +env+ added to its environment, in +chdir+,
      # and raises Failure unless it succeeds or exits with one of the
      # statuses in +accepting+, for a command whose status says that
      # there was nothing for it to do.
      def run(*command, env: {}, chdir: Dir.pwd, accepting: [])
        @out.puts "+ #{command.join(' ')}"
        pid = @process.spawn(env, *command, chdir:, in: File::NULL)
        _, status = @process.wait2(pid)
        raise Failure, "#{command.join(' ')} failed (#{status})" unless status.success? || accepting.include?(status.exitstatus)
      rescue SystemCallError => e
        raise Failure, "could not run #{command.first}: #{e.message}"
      end

      # The standard output of +command+, which raises Failure unless it
      # succeeds, with what it wrote on standard error.
      def capture(*command, env: {})
        output, error, status = @open3.capture3(env, *command, stdin_data: "")
        raise Failure, "#{command.join(' ')} failed (#{status}): #{error.strip}" unless status.success?

        output
      rescue SystemCallError => e
        raise Failure, "could not run #{command.first}: #{e.message}"
      end

      # Starts +command+, with +env+ added to its environment, in a
      # process group of its own, with its output on +out+, and returns
      # its pid, for a program that goes on running, such as an emulator.
      def start(*command, env: {}, out: File::NULL)
        @out.puts "+ #{command.join(' ')} &"
        @process.spawn(env, *command, in: File::NULL, out:, err: %i[child out], pgroup: true)
      end

      # Waits up to +seconds+ for the process +pid+ to end, and returns
      # whether it did; one still running then is ended, with its group.
      def finish(pid, seconds)
        return true if wait(pid, seconds)

        stop(pid)
        false
      end

      # Waits up to +seconds+ for the process +pid+ to end, and returns
      # whether it did, leaving one still running as it is.
      def wait(pid, seconds)
        deadline = @clock.call + seconds
        loop do
          return true if @process.wait(pid, Process::WNOHANG)
          return false if @clock.call >= deadline

          @sleeper.call(1)
        end
      end

      # Ends the process +pid+, which start started, with its group, and
      # waits for it. One that has already ended is no failure: kill
      # answers ESRCH for a group with no process, and on macOS EPERM for
      # the group of a process that ended and wasn't waited for yet.
      def stop(pid)
        begin
          @process.kill(:KILL, -pid)
        rescue Errno::ESRCH, Errno::EPERM
          nil
        end
        @process.wait(pid)
      end
    end
  end
end
