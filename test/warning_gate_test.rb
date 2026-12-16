# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/warning_gate"

# What a run of the tests does when Ruby prints a warning (tasks/warning_gate.rb).
class WarningGateTest < Minitest::Test
  # Stands in for Warning, which prints each warning it is given.
  class Printer
    attr_reader :printed

    def initialize
      @printed = []
    end

    def warn(message, category: nil)
      @printed << [message, category]
    end
  end

  def setup
    @gate = WarningGate.new
    @printer = Printer.new
    @printer.singleton_class.prepend(@gate.listener)
  end

  def test_the_gate_keeps_each_warning_and_lets_it_print_with_its_category
    @printer.warn("a.rb:1: warning: first\n")
    @printer.warn("b.rb:2: warning: second\n", category: :deprecated)

    assert_equal ["a.rb:1: warning: first\n", "b.rb:2: warning: second\n"], @gate.heard
    assert_equal [["a.rb:1: warning: first\n", nil], ["b.rb:2: warning: second\n", :deprecated]], @printer.printed
  end

  def test_a_message_a_tool_prints_on_purpose_is_not_a_ruby_warning_and_still_prints
    @printer.warn("pin_check.rb: warning: nothing to pin\n")
    @printer.warn("Downloading http://127.0.0.1/x\n")

    assert_empty @gate.heard
    assert_equal 2, @printer.printed.size
  end

  def test_a_run_that_heard_a_warning_ends_with_status_1_saying_how_many
    @printer.warn("a.rb:1: warning: first\n")
    @printer.warn("a.rb:2: warning: second\n")
    stream = StringIO.new

    error = assert_raises(SystemExit) { @gate.finish(stream:) }

    assert_equal 1, error.status
    assert_includes stream.string, "printed 2 Ruby warning(s)"
  end

  def test_a_run_that_heard_none_ends_as_the_tests_did
    stream = StringIO.new

    @gate.finish(stream:)

    assert_empty stream.string
  end
end
