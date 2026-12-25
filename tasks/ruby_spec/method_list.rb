# frozen_string_literal: true

require "open3"

module RubySpec
  # The methods one ruby defines, by whether it implements them, as
  # list_methods.rb prints them: Process.fork for a class's or a module's
  # own, and String#crypt for its instances'.
  MethodList = Data.define(:implemented, :unimplemented) do
    # The list in +text+, what list_methods.rb printed, among whatever an
    # extension printed as it loaded. Raises RubySpec::Error when it holds
    # no method.
    def self.parse(text)
      implemented, unimplemented = ["+", "-"].map { |mark| text.scan(/^#{Regexp.escape(mark)} (\S+)$/).flatten }
      raise Error, "the ruby listed no method:\n#{text}" if implemented.empty?

      new(implemented:, unimplemented:)
    end

    # The list of the ruby whose program is +ruby+, started with +flags+.
    # A GEM_HOME of whoever runs the check would add gems of other
    # rubies.
    def self.of(ruby, flags: [])
      text, status = Open3.capture2e({ "GEM_HOME" => nil }, ruby, *flags, LIST_METHODS)
      raise Error, "#{ruby} couldn't list its methods:\n#{text}" unless status.success?

      parse(text)
    end
  end

  # What a ruby runs to list its methods.
  LIST_METHODS = File.join(__dir__, "list_methods.rb")
end
