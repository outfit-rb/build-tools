# frozen_string_literal: true

require "psych"
require_relative "test_helper"
require_relative "../tasks/ruby_spec"

# The file of everything a platform's rubies may fail, skip, or lack.
class RubySpecExceptionsTest < Minitest::Test
  Exceptions = RubySpec::Exceptions

  # An example's reason says what it does that fails, and then what makes
  # it fail there.
  def test_an_example_is_listed_with_what_it_does_and_the_reason_that_rests_on
    entry = Exceptions.examples("android").fetch("core: Dir.scan handles character devices")

    assert_match(/\ALists .+\. Android refuses .+\.\z/, entry.reason)
    refute entry.varies
    assert Exceptions.examples("ios").fetch("core: Process.groups gets an Array of the gids of groups in the supplemental group access list").varies
  end

  def test_a_platform_the_file_doesnt_name_may_fail_nothing
    assert_empty Exceptions.examples("wasm32-wasi")
  end

  def test_the_two_musl_platforms_share_what_the_file_lists
    assert_equal Exceptions.examples("x86_64-linux-musl"), Exceptions.examples("aarch64-linux-musl")
  end

  # A reason is written once, however many platforms it holds on, and each
  # platform has only the exceptions that name it.
  def test_a_reason_is_shared_by_the_platforms_that_its_exceptions_name
    reasons = [
      {
        "because" => "No terminal.",
        "varies" => true,
        "exceptions" => [
          { "platforms" => %w[linux windows], "examples" => { "core: IO#tty? is true" => "Opens one." } },
          { "platforms" => %w[linux], "examples" => { "core: IO.popen reads" => "Reads one." } },
          { "platforms" => %w[linux], "methods" => { "IO#pressed?" => "Reads a key." } },
        ],
      },
    ]

    assert_equal({ "core: IO#tty? is true" => Exceptions::Entry.new(reason: "Opens one. No terminal.", varies: true) }, Exceptions.examples("x64-mingw-ucrt", reasons))
    assert_equal ["core: IO#tty? is true", "core: IO.popen reads"], Exceptions.examples("x86_64-linux", reasons).keys
  end

  # ruby/spec's own code skips these on every platform.
  def test_every_platforms_ruby_skips_what_ruby_spec_always_skips
    skipped = "library: BigDecimal#div with precision set to 0 with Object tries to coerce the other operand to self"

    Exceptions::NAMES.each_key { |platform| assert_includes Exceptions.examples(platform).keys, skipped, platform }
  end

  def test_the_file_says_who_may_edit_it_as_the_licensing_rulings_do
    line = "ONLY HUMANS MAY EDIT THIS FILE!"

    assert_equal "# #{line}\n", File.open(Exceptions::FILE, &:readline)
    assert_equal "<!-- #{line} -->\n", File.open(File.expand_path("../docs/contributors/licensing.md", __dir__), &:readline)
    assert_equal File.expand_path("../#{Exceptions::PATH}", __dir__), Exceptions::FILE
  end

  # A person writes the file by hand, so a misspelled key or platform,
  # which would list nothing without a word, fails here.
  def test_every_reason_has_evidence_and_every_exception_a_platform_and_a_sentence_of_its_own
    Exceptions.reasons.each do |reason|
      because = reason.fetch("because")

      assert_equal %w[because evidence exceptions], reason.keys - %w[varies], because
      assert_match(/\A[A-Za-z].+\.\z/, because)
      assert_equal true, reason.fetch("varies", true), because
      refute_empty reason.fetch("evidence"), because
      reason.fetch("evidence").each { |url| assert_match %r{\Ahttps://\S+\z}, url }
      reason.fetch("exceptions").each { |group| check(group, because) }
    end
  end

  private def check(group, because)
    platforms, *kinds = group.keys

    assert_equal "platforms", platforms, because
    refute_empty kinds, because
    assert_empty kinds - %w[examples methods], because
    refute_empty group.fetch("platforms"), because
    assert_empty group.fetch("platforms") - Exceptions::NAMES.values, because
    kinds.flat_map { |kind| group.fetch(kind).to_a }.each { |name, sentence| assert_match(/\A[A-Z].+\.\z/, sentence, name) }
  end

  # YAML keeps the last of two entries with one key, without a word, and a
  # platform's list the last of two reasons for one example, so one listed
  # twice would hide a reason.
  def test_each_exception_is_listed_once_for_a_platform
    listed = nodes(Psych.parse_file(Exceptions::FILE).root).flat_map do |group|
      %w[examples methods].flat_map do |kind|
        mapping = group[kind] or next []
        group.fetch("platforms").children.map(&:value).product(mapping.children.each_slice(2).map { |key, _| key.value })
      end
    end

    refute_empty listed
    assert_empty listed.tally.select { |_, times| times > 1 }
  end

  # Each group of exceptions under the YAML node +root+, as its nodes by
  # key.
  private def nodes(root)
    root.children.flat_map do |reason|
      exceptions = reason.children.each_slice(2).find { |key, _| key.value == "exceptions" }.last
      exceptions.children.map { |group| group.children.each_slice(2).to_h { |key, value| [key.value, value] } }
    end
  end
end
