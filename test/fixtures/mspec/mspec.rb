# frozen_string_literal: true

# Stands in for MSpec where a test loads the configuration that ruby/spec
# runs with on a phone (test/ruby_spec_configuration_test.rb): what the
# configuration calls, doing what MSpec's own does (spec/mspec's
# lib/mspec/runner/mspec.rb and lib/mspec/helpers/ruby_exe.rb in Ruby's
# source).
class SkippedSpecError < StandardError; end
class SpecExpectationNotMetError < StandardError; end
class SpecExpectationNotFoundError < StandardError; end

# The command MSpec's own gives, with the program's name alone.
def ruby_cmd(code, options) = ["ruby", options[:options], ("-e #{code.inspect}" if code), options[:args]].compact.join(" ")

ExceptionState = Data.define(:state, :location, :exception) do
  def message = exception.message
end

module MSpec
  @skips = []
  @reported = []
  @registered = []

  class << self
    attr_reader :skips, :reported, :registered, :current

    def register(action, object) = registered << [action, object]
    def actions(action, *arguments) = reported << [action, *arguments]

    def protect(_location)
      yield
      true
    rescue SkippedSpecError => e
      skips << [e, nil]
      false
    end
  end
end
