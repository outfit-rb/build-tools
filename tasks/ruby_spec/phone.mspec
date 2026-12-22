# frozen_string_literal: true

# MSpec's configuration for ruby/spec in a phone's app (RubySpec::Phone),
# which mspec-run loads after ruby/spec's default.mspec, and after the
# device's own, so that MSpec's results name every example that skips
# itself.
require "mspec"

# Gives MSpec's results an exception for each example that skips itself,
# which MSpec leaves out of them: a skipped example checked nothing of the
# ruby, so the platform's list has to say why. RubySpec::Result tells it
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
