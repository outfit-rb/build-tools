# frozen_string_literal: true

require "minitest"

# Fails a run of the tests that prints a Ruby warning. CONTRIBUTING.md,
# "Quality gates", asks for zero warnings, and ruby -w only prints them,
# so a run whose tests all pass ended green with the warning scrolled
# past. WarningGate.install, which tasks/test.rake runs before the tests
# load, listens to Warning.warn, and fails the run once Minitest has
# finished, so that the report of the tests is complete first.
#
# The warning gem (1.6.0, MIT, by Jeremy Evans: rubygems.org/gems/warning,
# lib/warning.rb) could stand in for the listener below, with
# Warning.process("", RUBY_WARNING => callable). It would replace eight
# lines and leave #finish, the hook that ends the run, to write. It also
# brings 300 lines that ignore, deduplicate, and raise on warnings,
# which this gate has no use for, and one more gem to lock and update.
# Ruby 4.1 has no -W:error category, and Minitest 6.0's test task only
# turns -w on, so neither fails a run.
class WarningGate
  # What Ruby's warnings read like: "file.rb:3: warning: method redefined".
  # Kernel#warn calls Warning.warn too, for every message a tool prints
  # on purpose and a test captures, so the text tells the two apart.
  RUBY_WARNING = /:\d+: warning: /

  # The text of every Ruby warning heard so far.
  attr_reader :heard

  def initialize
    @heard = []
  end

  # Starts the gate for the run in this process.
  def self.install
    gate = new
    Warning.singleton_class.prepend(gate.listener)
    Minitest.after_run { gate.finish }
  end

  # A module that keeps each Ruby warning given to +warn+ and then lets
  # it print.
  def listener
    heard = @heard
    Module.new do
      define_method(:warn) do |message, **options|
        heard << message if RUBY_WARNING.match?(message)
        super(message, **options)
      end
    end
  end

  # Ends the process with status 1 and says why when a warning was heard.
  def finish(stream: $stderr)
    return if heard.empty?

    stream.puts "❌ The tests printed #{heard.size} Ruby warning(s), shown above; CONTRIBUTING.md, \"Quality gates\", allows none"
    exit 1
  end
end
