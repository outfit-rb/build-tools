# frozen_string_literal: true

require "json"
require "stringio"
require_relative "test_helper"
require_relative "../tasks/pin_check"

# The checks the pin watch makes of a move before it commits it.
class PinCheckTest < Minitest::Test
  OLD = "https://example.com/libffi-3.5.2.tar.gz"
  NEW = "https://example.com/libffi-3.8.1.tar.gz"

  # A cache that serves each URL of +good+ and refuses every other, as
  # DownloadCache refuses a file whose SHA-256 is not the pin's.
  class Cache
    attr_reader :asked

    def initialize(*good)
      @good = good
      @asked = []
    end

    def fetch(url, sha256, mirrors: [])
      @asked << url
      @asked.concat(mirrors)
      raise Outfit::Error, "the SHA-256 of #{url} is not #{sha256}" if ([url, *mirrors] & @good).empty?

      "/cache/#{sha256}"
    end
  end

  def sources(url, sha256) = "mobile:\n  libffi:\n    version: r30\n    url: #{url}\n    sha256: #{sha256}\nmusl:\n  libffi:\n    url: #{url}\n    sha256: #{sha256}\nother:\n  url: #{OLD}\n  sha256: aa\n"

  def licenses(version) = "components:\n  - id: libffi-mobile\n    version: #{version}\n"

  def check(cache, licensed: "3.8.1", entry: { "pins" => ["mobile.libffi"], "licenses" => ["libffi-mobile"] })
    before = { "inputs/sources.yml" => sources(OLD, "aa"), "inputs/licenses.yml" => licenses("3.5.2") }
    after = { "inputs/sources.yml" => sources(NEW, "bb"), "inputs/licenses.yml" => licenses(licensed) }
    PinCheck.new(before:, after:, entry:, cache:).problems("3.8.1")
  end

  def test_a_move_whose_new_files_match_and_whose_licenses_name_it_passes
    cache = Cache.new(NEW)

    assert_empty check(cache)
    assert_equal [NEW], cache.asked, "only the files the move put in the pins are downloaded, each once"
  end

  # A move's check downloads as a build does, from a mirror when the URL
  # can't serve the file.
  def test_a_new_file_is_checked_from_a_mirror_of_its_pin_too
    mirror = "https://mirror.example.com/libffi-3.8.1.tar.gz"
    pins = -> (url, sha256, mirrors) { "other:\n  url: #{url}\n  sha256: #{sha256}\n  mirrors: [#{mirrors}]\n" }
    before = { "inputs/sources.yml" => pins.call(OLD, "aa", ""), "inputs/licenses.yml" => licenses("3.5.2") }
    after = { "inputs/sources.yml" => pins.call(NEW, "bb", mirror), "inputs/licenses.yml" => licenses("3.8.1") }
    cache = Cache.new(mirror)

    assert_empty PinCheck.new(before:, after:, entry: { "pins" => ["other"] }, cache:).problems("3.8.1")
    assert_equal [NEW, mirror], cache.asked
  end

  def test_a_new_file_that_does_not_match_its_sha256_fails
    assert_match(/\A#{Regexp.escape(NEW)} is not the file whose SHA-256 the pin records as bb/, check(Cache.new).join)
  end

  def test_an_entry_of_the_license_map_that_does_not_name_the_new_release_fails
    assert_equal ["inputs/licenses.yml's libffi-mobile does not name 3.8.1"], check(Cache.new(NEW), licensed: "3.5.2")
    assert_equal ["inputs/licenses.yml has no entry libffi-musl"],
      check(Cache.new(NEW), entry: { "pins" => ["mobile.libffi"], "licenses" => ["libffi-mobile", "libffi-musl"] })
  end

  # An Alpine package's entries name its upstream version, without the
  # build number apk adds.
  def test_an_entry_of_an_alpine_package_names_its_upstream_version
    entry = { "pins" => ["mobile.libffi"], "package" => "libffi", "licenses" => ["libffi-mobile"] }
    before = { "inputs/sources.yml" => sources(OLD, "aa"), "inputs/licenses.yml" => licenses("3.5.2") }
    after = { "inputs/sources.yml" => sources(NEW, "bb"), "inputs/licenses.yml" => licenses("3.8.1") }

    assert_empty PinCheck.new(before:, after:, entry:, cache: Cache.new(NEW)).problems("3.8.1-r2")
  end

  # MSYS2's set names each package file by its path below the mirror, and
  # each new file and its signature are downloaded and checked.
  def test_each_new_file_of_an_msys2_set_and_its_signature_are_checked
    msys2 = -> (file, sha256) { "msys2:\n  packages:\n    version: \"2026-12-05\"\n    x64-mingw-ucrt:\n      mingw/ucrt64/#{file}: {sha256: #{sha256}, signature: #{sha256.tr('a', 'b')}}\n" }
    before = { "inputs/sources.yml" => msys2.call("foo-2.0-1-any.pkg.tar.zst", "a" * 64), "inputs/licenses.yml" => licenses("2.0") }
    after = { "inputs/sources.yml" => msys2.call("foo-2.1-1-any.pkg.tar.zst", "ac" * 32), "inputs/licenses.yml" => licenses("2.1") }
    entry = { "pins" => ["msys2.packages"], "mirror" => "https://repo.msys2.org" }
    url = "https://repo.msys2.org/mingw/ucrt64/foo-2.1-1-any.pkg.tar.zst"
    cache = Cache.new(url)

    assert_equal ["#{url}.sig is not the file whose SHA-256 the pin records as #{'bc' * 32}: the SHA-256 of #{url}.sig is not #{'bc' * 32}"],
      PinCheck.new(before:, after:, entry:, cache:).problems("2026-12-08")
    assert_equal [url, "#{url}.sig"], cache.asked
  end

  # The NDK's entries name the release its pins carry beside the
  # revision the watch compares.
  def test_an_entry_of_a_release_names_the_release_the_pin_now_carries
    entry = { "pins" => ["mobile.libffi"], "release" => { "field" => "version", "licenses" => ["libffi-mobile"] } }

    assert_equal ["inputs/licenses.yml's libffi-mobile does not name r30"], check(Cache.new(NEW), entry:)
  end

  # The command line of tasks/pin_check.rb, on checkouts of its own: the
  # tools' with the list of upstreams, and the caller's, with the
  # pins as the pin watch left them and the move, a file changed that
  # no commit holds yet.
  def checkout(folder, name, files)
    root = File.join(folder, name)
    files.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(root, path)))
      File.write(File.join(root, path), text)
    end
    git = ["git", "-C", root, "-c", "user.name=Test", "-c", "user.email=test@example.com"]
    system(*git, "init", "--quiet", exception: true)
    system(*git, "add", ".", exception: true)
    system(*git, "commit", "--quiet", "-m", "chore: pin", exception: true)
    root
  end

  UPSTREAMS = "watched:\n  libffi:\n    pins: [mobile.libffi]\n    licenses: [libffi-mobile]\n    verified:\n      docs/versions.md: {}\nunwatched: {}\n"

  def command(folder, report: [{ "name" => "libffi", "status" => "newer", "newer" => "3.8.1" }], moved: true, caller: false, good: [NEW])
    tools = checkout(folder, "tools", "inputs/upstreams.yml" => UPSTREAMS, "inputs/sources.yml" => sources(OLD, "aa"),
      "inputs/licenses.yml" => licenses("3.5.2"), "docs/versions.md" => "3.5.2\n")
    root = caller ? checkout(folder, "caller", "inputs/sources.yml" => sources(OLD, "aa"), "inputs/licenses.yml" => licenses("3.5.2")) : tools
    if moved
      File.write(File.join(root, "inputs/sources.yml"), sources(NEW, "bb"))
      File.write(File.join(root, "inputs/licenses.yml"), licenses("3.8.1"))
    end
    File.write(File.join(folder, "report.json"), JSON.generate(report))
    cache = Cache.new(*good)
    err = StringIO.new
    arguments = [File.join(folder, "report.json"), "libffi", *(["--caller", root] if caller)]
    [PinCheck.main(arguments, tools:, err:, cache: -> (_folder) { cache }), err.string, cache.asked]
  end

  def test_the_command_passes_a_move_whose_files_match_and_says_nothing
    Dir.mktmpdir do |folder|
      assert_equal [0, "", [NEW]], command(folder)
    end
  end

  def test_the_command_says_what_is_wrong_with_the_move_and_fails
    Dir.mktmpdir do |folder|
      status, err, = command(folder, good: [])

      assert_equal 1, status
      assert_match(/\Alibffi: #{Regexp.escape(NEW)} is not the file whose SHA-256 the pin records as bb/, err)
    end
  end

  def test_the_command_fails_when_the_report_has_no_such_pin
    Dir.mktmpdir do |folder|
      status, err, = command(folder, report: [])

      assert_equal [1, "#{File.join(folder, 'report.json')} has no libffi\n"], [status, err]
    end
  end

  # The pins are read at HEAD, so a checkout that holds none has nothing
  # to compare the move with.
  def test_the_command_fails_in_a_checkout_that_has_no_commit_to_compare_with
    Dir.mktmpdir do |folder|
      FileUtils.mkdir_p(File.join(folder, "inputs"))
      File.write(File.join(folder, "report.json"), JSON.generate([{ "name" => "libffi", "newer" => "3.8.1" }]))
      File.write(File.join(folder, "inputs/upstreams.yml"), UPSTREAMS)
      File.write(File.join(folder, "inputs/sources.yml"), sources(NEW, "bb"))
      system("git", "-C", folder, "init", "--quiet", exception: true)
      err = StringIO.new

      status = PinCheck.main([File.join(folder, "report.json"), "libffi"], tools: folder, err:)

      assert_equal 1, status
      assert_match(%r{\Agit show HEAD:inputs/sources.yml failed: .*HEAD}, err.string)
    end
  end

  # The files an upstream's entry lists as verified are build-tools' own,
  # so a calling repository has none to read, and moves its pins without
  # them.
  def test_a_calling_repositorys_move_is_checked_without_the_files_only_build_tools_holds
    Dir.mktmpdir do |folder|
      assert_equal [0, "", [NEW]], command(folder, caller: true)
    end
  end
end
