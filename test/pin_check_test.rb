# frozen_string_literal: true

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

    def fetch(url, sha256)
      @asked << url
      raise Fledge::Error, "the SHA-256 of #{url} is not #{sha256}" unless @good.include?(url)

      "/cache/#{sha256}"
    end
  end

  def sources(url, sha256) = "mobile:\n  libffi:\n    version: r30\n    url: #{url}\n    sha256: #{sha256}\nmusl:\n  libffi:\n    url: #{url}\n    sha256: #{sha256}\nother:\n  url: #{OLD}\n  sha256: aa\n"

  def licenses(version) = "components:\n  - id: libffi-mobile\n    version: #{version}\n"

  def check(cache, licensed: "3.8.1", entry: { "pins" => ["mobile.libffi"], "licenses" => ["libffi-mobile"] })
    before = { "runtime/sources.yml" => sources(OLD, "aa"), "runtime/licenses.yml" => licenses("3.5.2") }
    after = { "runtime/sources.yml" => sources(NEW, "bb"), "runtime/licenses.yml" => licenses(licensed) }
    PinCheck.new(before:, after:, entry:, cache:).problems("3.8.1")
  end

  def test_a_move_whose_new_files_match_and_whose_licenses_name_it_passes
    cache = Cache.new(NEW)

    assert_empty check(cache)
    assert_equal [NEW], cache.asked, "only the files the move put in the pins are downloaded, each once"
  end

  def test_a_new_file_that_does_not_match_its_sha256_fails
    assert_match(/\A#{Regexp.escape(NEW)} is not the file whose SHA-256 the pin records as bb/, check(Cache.new).join)
  end

  def test_an_entry_of_the_license_map_that_does_not_name_the_new_release_fails
    assert_equal ["runtime/licenses.yml's libffi-mobile does not name 3.8.1"], check(Cache.new(NEW), licensed: "3.5.2")
    assert_equal ["runtime/licenses.yml has no entry libffi-musl"],
      check(Cache.new(NEW), entry: { "pins" => ["mobile.libffi"], "licenses" => ["libffi-mobile", "libffi-musl"] })
  end

  # An Alpine package's entries name its upstream version, without the
  # build number apk adds.
  def test_an_entry_of_an_alpine_package_names_its_upstream_version
    entry = { "pins" => ["mobile.libffi"], "package" => "libffi", "licenses" => ["libffi-mobile"] }
    before = { "runtime/sources.yml" => sources(OLD, "aa"), "runtime/licenses.yml" => licenses("3.5.2") }
    after = { "runtime/sources.yml" => sources(NEW, "bb"), "runtime/licenses.yml" => licenses("3.8.1") }

    assert_empty PinCheck.new(before:, after:, entry:, cache: Cache.new(NEW)).problems("3.8.1-r2")
  end

  # MSYS2's set names each package file by its path below the mirror, and
  # each new file and its signature are downloaded and checked.
  def test_each_new_file_of_an_msys2_set_and_its_signature_are_checked
    msys2 = -> (file, sha256) { "msys2:\n  packages:\n    version: \"2026-12-05\"\n    x64-mingw-ucrt:\n      mingw/ucrt64/#{file}: {sha256: #{sha256}, signature: #{sha256.tr('a', 'b')}}\n" }
    before = { "runtime/sources.yml" => msys2.call("foo-2.0-1-any.pkg.tar.zst", "a" * 64), "runtime/licenses.yml" => licenses("2.0") }
    after = { "runtime/sources.yml" => msys2.call("foo-2.1-1-any.pkg.tar.zst", "ac" * 32), "runtime/licenses.yml" => licenses("2.1") }
    entry = { "pins" => ["msys2.packages"], "mirror" => "https://repo.msys2.org" }
    url = "https://repo.msys2.org/mingw/ucrt64/foo-2.1-1-any.pkg.tar.zst"
    cache = Cache.new(url)

    assert_equal ["#{url}.sig is not the file whose SHA-256 the pin records as #{'bc' * 32}: the SHA-256 of #{url}.sig is not #{'bc' * 32}"],
      PinCheck.new(before:, after:, entry:, cache:).problems("2026-12-08")
    assert_equal [url, "#{url}.sig"], cache.asked
  end

  # A set of Debian packages names each file by its path below its
  # platform's archive, and each new file is downloaded and checked.
  def test_each_new_file_of_a_set_of_debian_packages_is_checked_below_its_platforms_archive
    debs = lambda do |file, sha256|
      "debs:\n  version: \"2026-12-05\"\n  archives:\n    aarch64-linux: https://ports.ubuntu.com/ubuntu-ports\n  packages:\n" \
        "    aarch64-linux:\n      pool/main/m/make/make_4.3-4.1build1_arm64.deb: #{'a' * 64}\n      pool/main/g/glibc/#{file}: #{sha256}\n"
    end
    before = { "runtime/sources.yml" => debs.call("libc6_2.35-0ubuntu3.19_arm64.deb", "b" * 64), "runtime/licenses.yml" => licenses("2.0") }
    after = { "runtime/sources.yml" => debs.call("libc6_2.35-0ubuntu3.20_arm64.deb", "c" * 64), "runtime/licenses.yml" => licenses("2.0") }
    url = "https://ports.ubuntu.com/ubuntu-ports/pool/main/g/glibc/libc6_2.35-0ubuntu3.20_arm64.deb"
    cache = Cache.new

    assert_equal ["#{url} is not the file whose SHA-256 the pin records as #{'c' * 64}: the SHA-256 of #{url} is not #{'c' * 64}"],
      PinCheck.new(before:, after:, entry: { "pins" => ["debs"], "suites" => ["jammy"] }, cache:).problems("2026-12-09")
    assert_equal [url], cache.asked
  end

  # The NDK's entries name the release its pins carry beside the
  # revision the watch compares.
  def test_an_entry_of_a_release_names_the_release_the_pin_now_carries
    entry = { "pins" => ["mobile.libffi"], "release" => { "field" => "version", "licenses" => ["libffi-mobile"] } }

    assert_equal ["runtime/licenses.yml's libffi-mobile does not name r30"], check(Cache.new(NEW), entry:)
  end

  # Gradle refuses any artifact its verification metadata has no entry
  # for, and only a run on each system can seed that metadata.
  def test_a_release_the_verification_metadata_has_no_entry_for_fails
    metadata = -> (version) { %(<component group="com.android.tools.build" name="gradle" version="#{version}">\n) }
    entry = { "pins" => ["mobile.libffi"], "verified" => { "gradle/verification-metadata.xml" => ["com.android.tools.build:gradle", "com.android:signflinger"] } }
    before = { "runtime/sources.yml" => sources(OLD, "aa"), "runtime/licenses.yml" => licenses("3.5.2") }
    after = -> (version) { { "runtime/sources.yml" => sources(OLD, "aa"), "runtime/licenses.yml" => licenses("3.5.2"), "gradle/verification-metadata.xml" => metadata.call(version) } }

    problems = PinCheck.new(before:, after: after.call("3.8.0"), entry:, cache: Cache.new).problems("3.8.1")
    assert_equal 2, problems.size
    assert_match(%r{\Agradle/verification-metadata.xml has no entry for com.android.tools.build:gradle 3.8.1: seed it on Linux, macOS, and Windows}, problems.first)
    assert_match(/com.android:signflinger 3.8.1/, problems.last)

    problems = PinCheck.new(before:, after: after.call("3.8.1"), entry:, cache: Cache.new).problems("3.8.1")
    assert_equal ["gradle/verification-metadata.xml has no entry for com.android:signflinger 3.8.1: seed it on Linux, macOS, and Windows with `ruby tasks/gradle_dependencies.rb seed STORE --write`, and land that before the move"], problems
  end
end
