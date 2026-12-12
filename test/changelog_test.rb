# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/changelog"

# How a move of a pin reads in a changelog's unreleased changes.
class ChangelogTest < Minitest::Test
  RELEASED = "## [0.1.0] - 2026-12-12\n\n### Added\n\n- rubies.yml.\n"

  def changelog = Changelog.new("CHANGELOG.md")

  def test_a_move_starts_the_changed_list_before_a_later_kind_of_change
    text = "# Changelog\n\n## [Unreleased]\n\n### Fixed\n\n- Something.\n\n#{RELEASED}"

    moved = changelog.moved(text, "OpenSSL", "3.5.4", "3.5.5")

    assert_equal "# Changelog\n\n## [Unreleased]\n\n### Changed\n\n- OpenSSL 3.5.5, from 3.5.4.\n\n### Fixed\n\n- Something.\n\n#{RELEASED}", moved
  end

  def test_a_move_joins_the_end_of_the_changed_list
    text = "## [Unreleased]\n\n### Changed\n\n- Ruby's master of 2026-12-10.\n\n#{RELEASED}"

    moved = changelog.moved(text, "libyaml", "0.2.5", "0.2.6")

    assert_includes moved, "### Changed\n\n- Ruby's master of 2026-12-10.\n- libyaml 0.2.6, from 0.2.5.\n\n## [0.1.0]"
  end

  def test_a_move_into_an_empty_unreleased_section_comes_before_the_last_release
    moved = changelog.moved("## [Unreleased]\n\n#{RELEASED}", "zlib", "1.3.1", "1.3.2")

    assert_equal "## [Unreleased]\n\n### Changed\n\n- zlib 1.3.2, from 1.3.1.\n\n#{RELEASED}", moved
  end

  # outfit-rb/builds' changelog, before its first release, ends with its
  # heading.
  def test_a_move_under_a_heading_that_ends_the_changelog_leaves_a_blank_line_after_it
    assert_equal "# Changelog\n\n## [Unreleased]\n\n### Changed\n\n- zlib 1.3.2, from 1.3.1.\n",
      changelog.moved("# Changelog\n\n## [Unreleased]\n", "zlib", "1.3.1", "1.3.2")
  end

  def test_a_second_move_keeps_the_version_the_first_moved_from
    once = changelog.moved("## [Unreleased]\n", "zlib", "1.3.1", "1.3.2")

    assert_equal once.sub("1.3.2", "1.3.3"), changelog.moved(once, "zlib", "1.3.2", "1.3.3")
  end

  def test_a_changelog_with_no_unreleased_section_takes_no_move
    error = assert_raises(Changelog::Error) { changelog.moved("# Changelog\n\n#{RELEASED}", "zlib", "1.3.1", "1.3.2") }

    assert_equal "CHANGELOG.md has no [Unreleased] section", error.message
  end
end
