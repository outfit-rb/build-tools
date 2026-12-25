# frozen_string_literal: true

# MSpec's configuration for every check of ruby/spec, which mspec-run
# loads after ruby/spec's default.mspec, and in a phone's app after the
# device's own, so that MSpec's results name every example that started,
# and every one that skipped itself.
require "mspec"
require "mspec/runner/formatters/yaml"

# Gives MSpec's results an exception for each example that skips itself,
# which MSpec leaves out of them: a skipped example checked nothing of the
# ruby, so there has to be a reason for it. RubySpec::Result tells it
# from a failure by its class, SkippedSpecError.
module SkippedExampleReported
  def protect(location, &)
    super.tap do
      until skips.empty?
        skip, = skips.shift
        actions :exception, ExceptionState.new(current&.state, location, skip)
      end
    end
  end
end
MSpec.singleton_class.prepend(SkippedExampleReported)

# The examples that started, in order. One that ruby/spec's guards leave
# out never starts, and MSpec says nothing of it, so only what the
# platform's other ruby started tells of it (RubySpec::Run#differences).
class StartedExamples
  attr_reader :descriptions

  def initialize = @descriptions = []

  def before(state) = @descriptions << state.description
end
STARTED_EXAMPLES = StartedExamples.new
MSpec.register :before, STARTED_EXAMPLES

# Ends MSpec's YAML with the examples that started, written as it writes
# its exceptions.
module StartedExamplesReported
  def finish
    super
    print "started:\n"
    STARTED_EXAMPLES.descriptions.each { |description| print "- ", description.inspect, "\n" }
  end
end
YamlFormatter.prepend(StartedExamplesReported)
