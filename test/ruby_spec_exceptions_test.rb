# frozen_string_literal: true

require "psych"
require_relative "test_helper"
require_relative "../tasks/release_docs"
require_relative "../tasks/ruby_spec"

# The file of everything a platform's rubies may fail, skip, or lack.
class RubySpecExceptionsTest < Minitest::Test
  Exceptions = RubySpec::Exceptions

  # The file's alibis, which Alibi alone writes.
  ALIBIS = File.expand_path("../#{ReleaseDocs::Exceptions::ALIBIS}", __dir__)

  def test_an_example_is_listed_with_what_it_does_and_whether_it_varies
    entry = Exceptions.on("android").fetch("core: Dir.scan handles character devices")

    assert_equal "Lists `/dev` to find a character device.", entry.does
    refute entry.varies
    assert Exceptions.on("ios").fetch("core: Process.groups gets an Array of the gids of groups in the supplemental group access list").varies
  end

  def test_a_platform_the_file_doesnt_name_may_fail_nothing
    assert_empty Exceptions.on("wasm32-wasi")
  end

  def test_the_two_musl_platforms_share_what_the_file_lists
    assert_equal Exceptions.on("x86_64-linux-musl"), Exceptions.on("aarch64-linux-musl")
  end

  # A group is written once, however many platforms its reason holds on,
  # and each platform has only the exceptions that name it.
  def test_a_group_is_shared_by_the_platforms_that_its_exceptions_name
    groups = {
      "no-terminal" => {
        "varies" => true,
        "exceptions" => [
          { "platforms" => %w[linux windows], "examples" => { "core: IO#tty? is true" => "Opens one." } },
          { "platforms" => %w[linux], "examples" => { "core: IO.popen reads" => "Reads one." } },
          { "platforms" => %w[linux], "methods" => { "IO#pressed?" => "Reads a key." } },
        ],
      },
    }

    assert_equal({ "core: IO#tty? is true" => Exceptions::Entry.new(does: "Opens one.", varies: true) }, Exceptions.on("x64-mingw-ucrt", groups))
    assert_equal ["core: IO#tty? is true", "core: IO.popen reads", "IO#pressed?"], Exceptions.on("x86_64-linux", groups).keys
  end

  # ruby/spec's own code skips these on every platform. Nothing is listed
  # for visionOS, whose rubies no caller has asked for: the maintainer
  # decides on its exceptions first (outfit-rb/build-tools#152).
  def test_every_platforms_ruby_skips_what_ruby_spec_always_skips
    skipped = "library: BigDecimal#div with precision set to 0 with Object tries to coerce the other operand to self"

    (Exceptions::NAMES.keys - %w[visionos]).each { |platform| assert_includes Exceptions.on(platform).keys, skipped, platform }
  end

  def test_the_file_says_who_decides_on_a_change_to_it_as_the_licensing_rulings_do
    assert_equal "# NO AGENT MAY COMMIT A CHANGE TO THIS FILE UNTIL THE MAINTAINER HAS OK'D THAT EXACT CHANGE!\n", File.open(Exceptions::FILE, &:readline)
    assert_equal "<!-- ONLY HUMANS MAY EDIT THIS FILE! -->\n", File.open(File.expand_path("../docs/contributors/licensing.md", __dir__), &:readline)
    assert_equal File.expand_path("../#{Exceptions::PATH}", __dir__), Exceptions::FILE
  end

  # A person writes the file by hand, so a misspelled key or platform,
  # which would list nothing without a word, fails here.
  def test_every_group_has_a_name_and_every_exception_a_platform_and_a_sentence_of_its_own
    Exceptions.groups.each do |name, group|
      assert_match(/\A[a-z0-9]+(?:-[a-z0-9]+)*\z/, name)
      assert_equal %w[exceptions], group.keys - %w[varies], name
      assert_equal true, group.fetch("varies", true), name
      group.fetch("exceptions").each { |some| check(some, name) }
    end
  end

  # Alibi fails for a group whose lines differ from its alibi's, whatever
  # their indent, which YAML reads. The docs show the alibis' copies of the
  # groups, so the two have to hold the same.
  def test_the_alibis_excuse_what_the_file_lists_each_with_a_reason_and_evidence
    excused = ReleaseDocs::Exceptions.excused(File.read(ALIBIS, encoding: Encoding::UTF_8))

    assert_equal Exceptions.groups.values.to_set, excused.to_set { |reason| reason.except("because", "evidence") }
    excused.each do |reason|
      because = reason.fetch("because")

      assert_match(/\A[A-Za-z].+\.\z/, because)
      refute_empty reason.fetch("evidence"), because
      reason.fetch("evidence").each { |url| assert_match %r{\Ahttps://\S+\z}, url }
    end
  end

  private def check(some, group)
    platforms, *kinds = some.keys

    assert_equal "platforms", platforms, group
    refute_empty kinds, group
    assert_empty kinds - %w[examples methods], group
    refute_empty some.fetch("platforms"), group
    assert_empty some.fetch("platforms") - Exceptions::NAMES.values, group
    kinds.flat_map { |kind| some.fetch(kind).to_a }.each { |name, sentence| assert_match(/\A[A-Z].+\.\z/, sentence, name) }
  end

  # YAML keeps the last of two entries with one key, without a word, and a
  # platform's list the last of two groups for one example, so one listed
  # twice would hide a group's.
  def test_each_exception_is_listed_once_for_a_platform
    listed = nodes(Psych.parse_file(Exceptions::FILE).root).flat_map do |some|
      %w[examples methods].flat_map do |kind|
        mapping = some[kind] or next []
        some.fetch("platforms").children.map(&:value).product(mapping.children.each_slice(2).map { |key, _| key.value })
      end
    end

    refute_empty listed
    assert_empty listed.tally.select { |_, times| times > 1 }
  end

  # The exceptions of each group under the YAML node +root+, by platforms,
  # as their nodes by key.
  private def nodes(root)
    root.children.each_slice(2).flat_map do |_, group|
      exceptions = group.children.each_slice(2).find { |key, _| key.value == "exceptions" }.last
      exceptions.children.map { |some| some.children.each_slice(2).to_h { |key, value| [key.value, value] } }
    end
  end
end
