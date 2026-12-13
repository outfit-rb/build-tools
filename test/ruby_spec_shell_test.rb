# frozen_string_literal: true

require "stringio"
require_relative "test_helper"
require_relative "../tasks/ruby_spec"

# How a phone's device starts the tools it drives, against stand-ins for
# Process and Open3, so no process starts.
class RubySpecShellTest < Minitest::Test
  Status = Struct.new(:success, :text, :exitstatus) do
    def success? = success
    def to_s = text
  end

  # Stands in for Process: records each spawn, and answers wait from
  # +ends+, a list of what each call of wait returns.
  class FakeProcess
    attr_reader :spawned, :killed

    def initialize(status: Status.new(true, "exit 0"), ends: [], raises: nil, kill_raises: nil)
      @status = status
      @ends = ends
      @raises = raises
      @kill_raises = kill_raises
      @spawned = []
      @killed = []
    end

    def spawn(*arguments)
      raise @raises if @raises

      @spawned << arguments
      42
    end

    def wait2(pid) = [pid, @status]
    def wait(pid, _flags = 0) = @ends.empty? ? pid : @ends.shift

    def kill(signal, pid)
      raise @kill_raises if @kill_raises

      @killed << [signal, pid]
    end
  end

  class FakeOpen3
    def initialize(answer = nil, raises: nil)
      @answer = answer
      @raises = raises
    end

    def capture3(*)
      raise @raises if @raises

      @answer
    end
  end

  def shell(**)
    RubySpec::Phone::Shell.new(out: StringIO.new, **)
  end

  def test_runs_a_command_and_says_it_first
    process = FakeProcess.new
    out = StringIO.new

    RubySpec::Phone::Shell.new(out:, process:).run("xcrun", "simctl", "boot", "A", env: { "X" => "1" }, chdir: "/w")

    assert_equal "+ xcrun simctl boot A\n", out.string
    assert_equal [[{ "X" => "1" }, "xcrun", "simctl", "boot", "A", { chdir: "/w", in: File::NULL }]], process.spawned
  end

  def test_a_command_that_fails_raises
    error = assert_raises(RubySpec::Phone::Shell::Failure) { shell(process: FakeProcess.new(status: Status.new(false, "exit 3"))).run("adb", "install") }

    assert_equal "adb install failed (exit 3)", error.message
  end

  def test_a_command_that_exits_with_a_status_it_accepts_doesnt_raise
    process = FakeProcess.new(status: Status.new(false, "exit 3", 3))

    shell(process:).run("xcrun", "simctl", "terminate", accepting: [3])

    assert_equal 1, process.spawned.size
  end

  def test_a_command_that_exits_with_a_status_it_doesnt_accept_raises
    process = FakeProcess.new(status: Status.new(false, "exit 148", 148))
    error = assert_raises(RubySpec::Phone::Shell::Failure) { shell(process:).run("xcrun", "simctl", "terminate", accepting: [3]) }

    assert_equal "xcrun simctl terminate failed (exit 148)", error.message
  end

  def test_a_command_that_cant_start_raises
    error = assert_raises(RubySpec::Phone::Shell::Failure) { shell(process: FakeProcess.new(raises: Errno::ENOENT.new("adb"))).run("adb") }

    assert_equal "could not run adb: No such file or directory - adb", error.message
  end

  def test_captures_what_a_command_writes
    assert_equal "UDID\n", shell(open3: FakeOpen3.new(["UDID\n", "", Status.new(true, "exit 0")])).capture("xcrun", "simctl", "create")
  end

  def test_a_captured_command_that_fails_raises_with_what_it_wrote_on_standard_error
    open3 = FakeOpen3.new(["", "No such runtime\n", Status.new(false, "exit 1")])
    error = assert_raises(RubySpec::Phone::Shell::Failure) { shell(open3:).capture("xcrun", "simctl", "create") }

    assert_equal "xcrun simctl create failed (exit 1): No such runtime", error.message
  end

  def test_a_captured_command_that_cant_start_raises
    error = assert_raises(RubySpec::Phone::Shell::Failure) { shell(open3: FakeOpen3.new(raises: Errno::ENOENT.new("xcrun"))).capture("xcrun") }

    assert_equal "could not run xcrun: No such file or directory - xcrun", error.message
  end

  def test_starts_a_program_that_goes_on_running_in_a_group_of_its_own
    process = FakeProcess.new

    pid = shell(process:).start("emulator", "-avd", "a", env: { "A" => "1" }, out: "/w/emulator.log")

    assert_equal 42, pid
    assert_equal [[{ "A" => "1" }, "emulator", "-avd", "a", { in: File::NULL, out: "/w/emulator.log", err: %i[child out], pgroup: true }]], process.spawned
  end

  def test_a_program_that_ends_in_time_is_finished
    process = FakeProcess.new(ends: [nil, 42])
    waits = []

    assert shell(process:, clock: -> { 0 }, sleeper: -> (seconds) { waits << seconds }).finish(42, 60)
    assert_equal [1], waits
    assert_empty process.killed
  end

  def test_a_program_still_running_at_the_deadline_is_ended_with_its_group
    process = FakeProcess.new(ends: [nil, nil])
    times = [0, 0, 61]

    refute shell(process:, clock: -> { times.shift }, sleeper: -> (_) {}).finish(42, 60)
    assert_equal [[:KILL, -42]], process.killed
  end

  def test_waiting_for_a_program_still_running_at_the_deadline_leaves_it_running
    process = FakeProcess.new(ends: [nil, nil])
    times = [0, 0, 61]

    refute shell(process:, clock: -> { times.shift }, sleeper: -> (_) {}).wait(42, 60)
    assert_empty process.killed
  end

  def test_stopping_a_program_ends_it_with_its_group
    process = FakeProcess.new

    shell(process:).stop(42)

    assert_equal [[:KILL, -42]], process.killed
  end

  # macOS answers EPERM for the group of a program that has ended and wasn't
  # waited for yet, as an app's launch is when the app ends while the check
  # samples it.
  def test_stopping_a_program_that_has_already_ended_is_no_failure_and_waits_for_it
    [Errno::EPERM, Errno::ESRCH].each do |error|
      waited = []
      process = FakeProcess.new(kill_raises: error)
      process.define_singleton_method(:wait) { |pid, *| waited << pid }

      shell(process:).stop(42)

      assert_equal [42], waited
    end
  end
end
