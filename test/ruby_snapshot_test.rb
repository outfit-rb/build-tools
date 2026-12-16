# frozen_string_literal: true

require "rubygems/package"
require "stringio"
require "zlib"
require_relative "test_helper"
require_relative "../tasks/download_cache"
require_relative "../tasks/ruby_snapshot"

# Ruby's source as tool/make-snapshot makes it from a commit of Ruby's
# master moves the pins of the rubies Outfit builds from source, and the
# license audit's entries of Ruby, to that tarball, and leaves everything
# else as it is.
class RubySnapshotTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  SHA = "7b1d8b0094e8258360200ff6cdbd4ab3e181882fa4c5b02aba1bee2289a431f1"

  # The headers that give a snapshot's version and revision, as Ruby's
  # master has them, less the lines between.
  HEADERS = {
    "snapshot-master/revision.h" => %(#define RUBY_REVISION "21ee43fb1e"\n#define RUBY_FULL_REVISION "21ee43fb1ea46e168a148b174ca1ce95c080e7cf"\n),
    "snapshot-master/version.h" => "# define RUBY_VERSION_MAJOR RUBY_API_VERSION_MAJOR\n#define RUBY_VERSION_TEENY 0\n#define RUBY_PATCHLEVEL -1\n",
    "snapshot-master/include/ruby/version.h" => "#define RUBY_API_VERSION_MAJOR 4\n#define RUBY_API_VERSION_MINOR 1\n#define RUBY_API_VERSION_TEENY 0\n",
    "snapshot-master/ext/x/revision.h" => %(#define RUBY_REVISION "0000000000"\n),
  }.freeze

  def snapshot = RubySnapshot.new(date: "2026-11-20", url: "https://github.com/ruby/ruby/tree/21ee43fb1e", sha256: SHA, revision: "21ee43fb1e", version: "4.1.0-dev")

  def headers(changes = {}) = HEADERS.merge(changes).transform_keys { |name| name.delete_prefix("snapshot-master/") }

  # ruby-build names Ruby's master by its version and dev (4.1.0-dev),
  # and the version.h of master gives a patch level of -1.
  def test_reads_the_version_from_the_headers
    assert_equal "4.1.0-dev", RubySnapshot.version(headers)
    assert_equal "4.1.3", RubySnapshot.version(headers("snapshot-master/version.h" => "#define RUBY_VERSION_TEENY 3\n#define RUBY_PATCHLEVEL 120\n"))
  end

  def test_headers_without_a_header_or_its_definition_fail
    assert_raises(RubySnapshot::Error) { RubySnapshot.version(headers.except("version.h")) }
    assert_raises(RubySnapshot::Error) { RubySnapshot.version(headers("snapshot-master/include/ruby/version.h" => "")) }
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
  # of Ruby.
  def test_moves_the_license_maps_entries_of_ruby_to_the_snapshot
    before = File.read(File.join(ROOT, "inputs", "licenses.yml"))
    after = snapshot.licenses(before)
    components = YAML.safe_load(after).fetch("components").to_h { |component| [component.fetch("id"), component] }

    assert_equal ["4.1.0-dev (21ee43fb1e)", "https://github.com/ruby/ruby/tree/21ee43fb1e"], components.fetch("ruby").values_at("version", "download")
    assert_equal ["21ee43fb1e"], components.fetch("ruby").fetch("embedded").map { |embedded| embedded.fetch("evidence") }
    assert_equal before.lines.size, after.lines.size
  end

  def test_a_license_map_that_cannot_be_moved_fails
    before = File.read(File.join(ROOT, "inputs", "licenses.yml"))
    revision = YAML.safe_load(before).fetch("components").find { |c| c.fetch("id") == "ruby" }.fetch("embedded").first.fetch("evidence")

    assert_raises(RubySnapshot::Error) { snapshot.licenses(before.sub("  - id: ruby\n", "  - id: ruby-elsewhere\n")) }
    assert_raises(RubySnapshot::Error) { snapshot.licenses(before.sub("  - id: ruby\n", "  - id: ruby\n    # evidence: \"#{revision}\"\n")) }
  end

  # `take` moves the pins of a checkout, and keeps the tarball in the
  # download cache under the URL the pins now give, so no build downloads
  # what no URL serves.
  def test_take_moves_the_pins_of_a_checkout_and_adds_the_tarball_to_the_cache
    Dir.mktmpdir do |directory|
      root = File.join(directory, "checkout")
      FileUtils.mkdir_p(File.join(root, "inputs"))
      %w[sources licenses].each { |name| FileUtils.cp(File.join(ROOT, "inputs", "#{name}.yml"), File.join(root, "inputs")) }
      artifact = File.join(directory, "artifact")
      FileUtils.mkdir(artifact)
      cache = DownloadCache.new(File.join(directory, "cache"))
      out = StringIO.new

      in_tarball(MADE, folder: artifact) do |tarball|
        sha256 = Digest::SHA256.file(tarball).hexdigest

        assert_equal 0, RubySnapshot.main(["take", artifact, sha256], root:, cache:, out:, err: StringIO.new)

        made = RubySnapshot.made(tarball, sha256)
        assert_equal "Ruby's master of 2026-12-09, 4.1.0-dev at 1e2f738477: #{made.url}, SHA-256 #{sha256}\n", out.string
        assert_equal made.pin(File.read(File.join(ROOT, "inputs", "sources.yml"))), File.read(File.join(root, "inputs", "sources.yml"))
        assert_equal made.licenses(File.read(File.join(ROOT, "inputs", "licenses.yml"))), File.read(File.join(root, "inputs", "licenses.yml"))
        assert_equal File.binread(tarball), File.binread(File.join(directory, "cache", sha256, "1e2f738477"))
      end
    end
  end

  def test_take_says_how_it_is_called_and_changes_nothing_when_it_is_called_otherwise
    ["take FOLDER", "keep FOLDER SHA", "take", ""].each do |line|
      err = StringIO.new

      assert_equal 1, RubySnapshot.main(line.split, root: "/no/such/checkout", cache: nil, out: StringIO.new, err:)
      assert_equal "usage: ruby tasks/ruby_snapshot.rb take FOLDER SHA256\n", err.string
    end
  end

  private def in_tarball(files, folder: nil, &)
    return write_tarball(files, folder, &) if folder

    Dir.mktmpdir { |made| write_tarball(files, made, &) }
  end

  private def write_tarball(files, folder)
    path = File.join(folder, "snapshot-master.tar.gz")
    io = StringIO.new
    Gem::Package::TarWriter.new(io) do |tar|
      files.each { |name, body| tar.add_file_simple(name, 0o644, body.bytesize) { |file| file.write(body) } }
    end
    Zlib::GzipWriter.open(path) { |gz| gz.write(io.string) }
    yield path
  end
end
