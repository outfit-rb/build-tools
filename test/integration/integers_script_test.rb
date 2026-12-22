# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../../tasks/ruby_spec"
require_relative "../../tasks/ruby_spec/phone"
require "open3"
require "rbconfig"

# The script that a phone's app runs to check that its Ruby uses GMP and
# computes right with it (RubySpec::Phone::INTEGERS_SCRIPT), run by the
# Ruby running these tests, with whatever GMP it has or none.
class IntegersScriptTest < Minitest::Test
  VERSION = defined?(Integer::GMP_VERSION) ? Integer::GMP_VERSION : "none"

  # What the script prints given +version+, with +changes+ to Ruby made
  # first, and whether it passed.
  def script(version, changes = "")
    out, status = Open3.capture2e(RbConfig.ruby, "-e", changes + RubySpec::Phone::INTEGERS_SCRIPT, version)
    [out, status.success?]
  end

  def test_a_ruby_of_the_gmp_it_should_have_whose_arithmetic_is_right_passes
    assert_equal ["Integer::GMP_VERSION is #{VERSION}, and arithmetic on Integers of up to 10,000 words is right\n", true], script(VERSION)
  end

  def test_a_ruby_of_another_gmp_fails
    out, passed = script("GMP 0.0.0")

    refute passed
    assert_match(/\AInteger::GMP_VERSION is #{Regexp.escape(VERSION)}.*, not GMP 0\.0\.0\n\z/, out)
  end

  # A wrong product of Integers of the size that GMP multiplies.
  def test_a_ruby_that_multiplies_wrong_fails
    out, passed = script(VERSION, "Integer.prepend(Module.new { def *(other) = bit_length > 6_000 ? super + 1 : super })\n")

    refute passed
    assert_includes out, "a product"
  end
end
