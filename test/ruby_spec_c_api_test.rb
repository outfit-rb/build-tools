# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/ruby_spec"

# Where the C API specs' extensions go, compiled for a phone before any
# spec looks for them.
class RubySpecCApiTest < Minitest::Test
  def test_each_extension_goes_where_its_spec_looks_and_is_newer_than_what_it_is_compiled_from
    Dir.mktmpdir do |spec|
      ext = File.join(spec, "ruby", "optional", "capi", "ext")
      FileUtils.mkdir_p(ext)
      %w[array_spec.c string_spec.c rubyspec.h].each { |name| File.write(File.join(ext, name), "") }
      compiled = []
      now = Time.at(2_000_000_000)

      RubySpec::Phone::CApi.new(spec, version: "4.0.0", extension: "so").compile(now:) do |source, output|
        compiled << [File.basename(source), output.delete_prefix("#{spec}/")]
        File.write(output, "")
      end

      assert_equal [%w[array_spec.c ruby/ext/ruby/4.0.0/array_spec.so], %w[string_spec.c ruby/ext/ruby/4.0.0/string_spec.so]], compiled
      assert_equal now, File.mtime(File.join(spec, "ruby", "ext", "ruby", "4.0.0", "array_spec.so"))
    end
  end
end
