# frozen_string_literal: true

require "psych"
require_relative "test_helper"
require_relative "../tasks/ruby_spec"

# The lists of the examples of ruby/spec that a platform's ruby may fail
# or skip.
class RubySpecFailingTest < Minitest::Test
  LISTS = RubySpec::Failing::LISTS

  # An example's reason says what it does that fails, and then the fact
  # of the platform that makes it fail.
  def test_an_example_is_listed_with_its_reason_and_the_fact_it_rests_on
    entry = RubySpec::Failing.on("android").fetch("core: Dir.scan handles character devices")

    assert_match(/\ALists .+\. Android refuses .+\.\z/, entry.reason)
    refute entry.varies
    assert RubySpec::Failing.on("ios").fetch("core: Process.groups gets an Array of the gids of groups in the supplemental group access list").varies
  end

  def test_a_platform_with_no_list_may_fail_nothing
    assert_empty RubySpec::Failing.on("wasm32-wasi")
  end

  def test_the_two_musl_platforms_share_a_list
    assert_equal RubySpec::Failing.on("x86_64-linux-musl"), RubySpec::Failing.on("aarch64-linux-musl")
  end

  # ruby/spec's own code skips these on every platform.
  def test_every_platforms_ruby_skips_what_ruby_spec_always_skips
    skipped = "library: BigDecimal#div with precision set to 0 with Object tries to coerce the other operand to self"

    LISTS.each_key { |platform| assert_includes RubySpec::Failing.on(platform).keys, skipped, platform }
  end

  # A platform with a file no platform reads would have a list nobody
  # checks.
  def test_every_list_is_some_platforms
    assert_equal Dir.children(RubySpec::Failing::FOLDER).sort, LISTS.values.uniq.map { |list| "#{list}.yml" }.sort
    assert_equal File.expand_path("../#{RubySpec::Failing::PATH}", __dir__), RubySpec::Failing::FOLDER
  end

  # Every fact is a sentence with the evidence for it, and every example
  # has a sentence of its own.
  def test_every_fact_has_evidence_and_every_example_a_sentence_of_its_own
    LISTS.each_key do |platform|
      RubySpec::Failing.facts(platform).each do |fact|
        assert_equal %w[because evidence examples], fact.keys - %w[varies], platform
        assert_match(/\A[A-Za-z].+\.\z/, fact.fetch("because"))
        assert_equal true, fact.fetch("varies", true)
        refute_empty fact.fetch("evidence")
        fact.fetch("evidence").each { |url| assert_match %r{\Ahttps://\S+\z}, url }
        fact.fetch("examples").each { |example, reason| assert_match(/\A[A-Z].+\.\z/, reason, example) }
      end
    end
  end

  # YAML keeps the last of two entries with one key, without a word, so
  # an example listed twice would hide one of its reasons.
  def test_each_example_is_listed_once
    LISTS.values.uniq.each do |list|
      document = Psych.parse_file(File.join(RubySpec::Failing::FOLDER, "#{list}.yml"))
      examples = document.root.children.flat_map do |fact|
        fact.children.each_slice(2).find { |key, _| key.value == "examples" }.last.children.each_slice(2).map { |key, _| key.value }
      end

      assert_equal examples.uniq, examples, list
    end
  end
end
