# frozen_string_literal: true

require "rubygems/package"
require "stringio"
require "zlib"
require_relative "test_helper"
require_relative "../tasks/ruby_snapshot"

# A day's snapshot of Ruby's master moves the pins of the rubies Outfit
# builds from source, and the license audit's entries of Ruby, to that
# snapshot, and leaves everything else as it is.
class RubySnapshotTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  SHA = "7b1d8b0094e8258360200ff6cdbd4ab3e181882fa4c5b02aba1bee2289a431f1"

  # snapshot-master.json as cache.ruby-lang.org served it on 2026-11-21,
  # less the sizes and the other digests.
  INDEX = <<~JSON
    [{"date":"2026-11-20","filename":{"gz":"snapshot-master.tar.gz","xz":"snapshot-master.tar.xz","zip":"snapshot-master.zip"},
      "sha256":{"gz":"#{SHA}","xz":"b273f67d267447af0a34f9f2f27f499e76e1f37132153500a6eb6abf327850f8"}}]
  JSON

  # The headers that give a snapshot's version and revision, as Ruby's
  # master has them, less the lines between.
  HEADERS = {
    "snapshot-master/revision.h" => %(#define RUBY_REVISION "21ee43fb1e"\n#define RUBY_FULL_REVISION "21ee43fb1ea46e168a148b174ca1ce95c080e7cf"\n),
    "snapshot-master/version.h" => "# define RUBY_VERSION_MAJOR RUBY_API_VERSION_MAJOR\n#define RUBY_VERSION_TEENY 0\n#define RUBY_PATCHLEVEL -1\n",
    "snapshot-master/include/ruby/version.h" => "#define RUBY_API_VERSION_MAJOR 4\n#define RUBY_API_VERSION_MINOR 1\n#define RUBY_API_VERSION_TEENY 0\n",
    "snapshot-master/ext/x/revision.h" => %(#define RUBY_REVISION "0000000000"\n),
  }.freeze

  def index = RubySnapshot::Index.parse(INDEX)

  def snapshot = RubySnapshot.new(date: "2026-11-20", url: index.url, sha256: SHA, revision: "21ee43fb1e", version: "4.1.0-dev")

  def test_reads_the_days_gzip_tarball_and_its_sha256_from_the_index
    assert_equal ["2026-11-20", "https://cache.ruby-lang.org/pub/ruby/snapshot/snapshot-master.tar.gz", SHA], index.to_h.values
  end

  def test_an_index_without_a_gzip_tarball_fails
    assert_raises(RubySnapshot::Error) { RubySnapshot::Index.parse('[{"date":"2026-11-20","filename":{},"sha256":{}}]') }
    assert_raises(RubySnapshot::Error) { RubySnapshot::Index.parse('[{"date":"2026-11-20","filename":{"gz":"a.tar.gz"},"sha256":{}}]') }
    assert_raises(RubySnapshot::Error) { RubySnapshot::Index.parse("[]") }
  end

  # ruby-build names Ruby's master by its version and dev (4.1.0-dev),
  # and the version.h of a snapshot of master gives a patch level of -1.
  def test_reads_the_revision_and_the_version_from_the_tarballs_headers
    in_tarball(HEADERS) do |tarball|
      assert_equal snapshot, RubySnapshot.from(index, tarball)
    end
  end

  def test_a_snapshot_of_a_release_branch_has_no_dev_in_its_version
    in_tarball(HEADERS.merge("snapshot-master/version.h" => "#define RUBY_VERSION_TEENY 3\n#define RUBY_PATCHLEVEL 120\n")) do |tarball|
      assert_equal "4.1.3", RubySnapshot.from(index, tarball).version
    end
  end

  def test_a_tarball_without_a_header_fails
    HEADERS.keys.first(3).each do |name|
      in_tarball(HEADERS.except(name)) do |tarball|
        assert_raises(RubySnapshot::Error, name) { RubySnapshot.from(index, tarball) }
      end
    end
  end

  def test_a_header_without_its_definition_fails
    in_tarball(HEADERS.merge("snapshot-master/revision.h" => "")) do |tarball|
      assert_raises(RubySnapshot::Error) { RubySnapshot.from(index, tarball) }
    end
  end

  # The revision.h tool/make-snapshot writes gives the day of the
  # revision's commit too, in Japan's time.
  MADE = HEADERS.merge(
    "ruby-source/revision.h" => %(#define RUBY_REVISION "1e2f738477"\n#define RUBY_FULL_REVISION "1e2f738477fd8d5b3e51f55dd5c4122831db1ea4"\n) +
      "#define RUBY_RELEASE_YEAR 2026\n#define RUBY_RELEASE_MONTH 12\n#define RUBY_RELEASE_DAY 9\n",
  ).except("snapshot-master/revision.h")

  # A tarball made in the calling run has no index and no URL that serves
  # it, so the license map's download, Ruby's repository at the
  # revision, is its URL too.
  def test_a_tarball_made_in_the_run_is_the_snapshot_its_headers_give
    in_tarball(MADE) do |tarball|
      sha256 = Digest::SHA256.file(tarball).hexdigest
      made = RubySnapshot.new(date: "2026-12-09", url: "https://github.com/ruby/ruby/tree/1e2f738477", sha256:, revision: "1e2f738477", version: "4.1.0-dev")

      assert_equal made, RubySnapshot.made(tarball, sha256.upcase)
    end
  end

  def test_a_tarball_made_in_the_run_needs_a_sha256
    in_tarball(MADE) do |tarball|
      ["", "abc", "#{'a' * 64}\n"].each do |sha256|
        error = assert_raises(RubySnapshot::Error) { RubySnapshot.made(tarball, sha256) }
        assert_equal "#{sha256.inspect} is not a SHA-256", error.message
      end
    end
  end

  def test_a_tarball_made_in_the_run_without_its_day_fails
    in_tarball(HEADERS) do |tarball|
      assert_raises(RubySnapshot::Error) { RubySnapshot.made(tarball, Digest::SHA256.file(tarball).hexdigest) }
    end
  end

  # An artifact of the run, downloaded into a folder, holds the tarball
  # under whatever name its job gave it.
  def test_the_tarball_of_a_folder_is_its_one_gzip_tarball
    Dir.mktmpdir do |folder|
      error = assert_raises(RubySnapshot::Error) { RubySnapshot.tarball(folder) }
      assert_equal "#{folder} holds no gzip tarball of Ruby's source", error.message

      File.write(File.join(folder, "ruby-source.tar.gz"), "")
      File.write(File.join(folder, "info.json"), "")
      assert_equal File.join(folder, "ruby-source.tar.gz"), RubySnapshot.tarball(folder)

      File.write(File.join(folder, "ruby-other.tar.gz"), "")
      error = assert_raises(RubySnapshot::Error) { RubySnapshot.tarball(folder) }
      assert_equal "#{folder} holds 2 gzip tarballs, ruby-other.tar.gz and ruby-source.tar.gz, where one of Ruby's source goes", error.message
    end
  end

  def test_the_record_reads_back_as_the_snapshot_it_was_written_from
    assert_equal snapshot, RubySnapshot.load(snapshot.dump)
    assert_includes snapshot.dump, %(date: '2026-11-20'\n)
  end

  def test_a_record_that_lacks_a_field_fails
    assert_raises(RubySnapshot::Error) { RubySnapshot.load(snapshot.dump.sub(/^revision: .*\n/, "")) }
  end

  # The real file, so a change to its shape fails here first.
  def test_moves_each_from_source_ruby_pin_to_the_snapshot_and_nothing_else
    before = File.read(File.join(ROOT, "inputs", "sources.yml"))
    after = snapshot.pin(before)
    pins = YAML.safe_load(after)

    RubySnapshot::FROM_SOURCE.each do |path|
      assert_equal({ "version" => "4.1.0-dev", "url" => snapshot.url, "sha256" => SHA }, pins.dig(*path).slice("version", "url", "sha256"))
    end
    old = YAML.safe_load(before)
    keys = RubySnapshot::FROM_SOURCE.map(&:first).uniq
    assert_equal old.except(*keys), pins.except(*keys)
    assert_equal before.lines.grep(/^\s*#/), after.lines.grep(/^\s*#/)
  end

  def test_pins_that_are_not_a_version_a_url_and_a_sha256_in_turn_fail
    pins = "ruby:\n  url: https://example.com/ruby.tar.gz\n  version: 4.1.0\n  sha256: #{'a' * 64}\n"

    error = assert_raises(RubySnapshot::Error) { snapshot.pin(pins) }
    assert_equal "inputs/sources.yml gives no version, url, and sha256 in turn for ruby", error.message
  end

  # The real file: the version, the download (Ruby's own repository at
  # the revision), and the evidence of the revision move, in the entry
  # of Ruby and in that of its win32/win32.c, which the Windows ruby
  # compiles into its DLL from the same source.
  def test_moves_the_license_maps_entries_of_ruby_to_the_snapshot
    before = File.read(File.join(ROOT, "inputs", "licenses.yml"))
    after = snapshot.licenses(before)
    components = YAML.safe_load(after).fetch("components").to_h { |component| [component.fetch("id"), component] }

    %w[ruby ruby-win32].each do |id|
      assert_equal ["4.1.0-dev (21ee43fb1e)", "https://github.com/ruby/ruby/tree/21ee43fb1e"], components.fetch(id).values_at("version", "download"), id
    end
    assert_equal ["21ee43fb1e"], components.fetch("ruby").fetch("embedded").map { |embedded| embedded.fetch("evidence") }
    assert_equal before.lines.size, after.lines.size
  end

  def test_a_license_map_that_cannot_be_moved_fails
    before = File.read(File.join(ROOT, "inputs", "licenses.yml"))
    revision = YAML.safe_load(before).fetch("components").find { |c| c.fetch("id") == "ruby" }.fetch("embedded").first.fetch("evidence")

    assert_raises(RubySnapshot::Error) { snapshot.licenses(before.sub("  - id: ruby\n", "  - id: ruby-elsewhere\n")) }
    assert_raises(RubySnapshot::Error) { snapshot.licenses(before.sub("  - id: ruby\n", "  - id: ruby\n    # evidence: \"#{revision}\"\n")) }
    assert_raises(RubySnapshot::Error) { snapshot.licenses(before.sub("  - id: ruby-win32\n", "  - id: ruby-elsewhere\n")) }
  end

  CHANGELOG = <<~MARKDOWN
    # Changelog

    ## [Unreleased]

    ## [0.1.0] - 2026-12-09

    ### Changed

    - Ruby's master of 2026-12-08, 4.1.0-dev at [0000000000](https://github.com/ruby/ruby/tree/0000000000).
  MARKDOWN

  ENTRY = "- Ruby's master of 2026-11-20, 4.1.0-dev at [21ee43fb1e](https://github.com/ruby/ruby/tree/21ee43fb1e).\n"

  # Cutter releases a run whose changelog lists something new, so the
  # day's snapshot is an entry of its own, and a released section is
  # left as it is.
  def test_the_changelog_gains_the_snapshot_under_unreleased
    assert_equal CHANGELOG.sub("## [Unreleased]\n", "## [Unreleased]\n\n### Changed\n\n#{ENTRY}"), snapshot.changelog(CHANGELOG)
  end

  # Unreleased says what the next release holds, which is one snapshot.
  def test_a_later_snapshot_replaces_the_one_not_yet_released
    older = RubySnapshot.new(date: "2026-11-19", url: index.url, sha256: SHA, revision: "1111111111", version: "4.1.0-dev")

    assert_equal snapshot.changelog(CHANGELOG), snapshot.changelog(older.changelog(CHANGELOG))
  end

  # Keep a Changelog orders its kinds of change: Added, Changed,
  # Deprecated, Removed, Fixed, Security.
  def test_the_entry_goes_under_changed_in_keep_a_changelogs_order
    added = CHANGELOG.sub("## [Unreleased]\n", "## [Unreleased]\n\n### Added\n\n- arm64_windows.\n\n### Fixed\n\n- A fix.\n")
    changed = added.sub("## [Unreleased]\n", "## [Unreleased]\n\n### Changed\n\n- A change.\n")

    assert_equal added.sub("### Fixed\n", "### Changed\n\n#{ENTRY}\n### Fixed\n"), snapshot.changelog(added)
    assert_equal changed.sub("### Changed\n\n", "### Changed\n\n#{ENTRY}"), snapshot.changelog(changed)
    only_added = CHANGELOG.sub("## [Unreleased]\n", "## [Unreleased]\n\n### Added\n\n- arm64_windows.\n")
    assert_equal only_added.sub("- arm64_windows.\n", "- arm64_windows.\n\n### Changed\n\n#{ENTRY}"), snapshot.changelog(only_added)
  end

  def test_a_changelog_without_unreleased_fails
    assert_raises(RubySnapshot::Error) { snapshot.changelog("# Changelog\n") }
  end

  private def in_tarball(files)
    Dir.mktmpdir do |folder|
      path = File.join(folder, "snapshot-master.tar.gz")
      io = StringIO.new
      Gem::Package::TarWriter.new(io) do |tar|
        files.each { |name, body| tar.add_file_simple(name, 0o644, body.bytesize) { |file| file.write(body) } }
      end
      Zlib::GzipWriter.open(path) { |gz| gz.write(io.string) }
      yield path
    end
  end
end
