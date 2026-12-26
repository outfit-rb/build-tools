# frozen_string_literal: true

require "tmpdir"
require_relative "test_helper"
require_relative "support/loopback_server"
require_relative "support/msys2_databases"
require_relative "support/webpki_crates"
require_relative "../tasks/pin_check"
require_relative "../tasks/pin_move"

# The move of a pin the watch found behind, on small checkouts written
# here, with upstreams' answers given by each test: the assets and
# digests are what GitHub listed for libffi and llvm-mingw on
# 2026-11-22.
class PinMoveTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  LIBFFI = "https://api.github.com/repos/libffi/libffi/releases?per_page=100"
  LIBFFI_381 = "https://github.com/libffi/libffi/releases/download/v3.8.1/libffi-3.8.1.tar.gz"
  LIBFFI_381_SHA256 = "81e879c094cc5ec3186c48510c6385ac6b3e866192e8bc71a35245703757ee40"
  OLD_SHA256 = "f3a3082a23b37c293a4fcd1053147b371f2ff91fa7ea1b2a52e335676bac82dc"

  SOURCES = <<~YAML
    # The phone rubies' libraries.
    mobile:
      # libffi, for fiddle.
      libffi:
        version: 3.5.2
        url: https://github.com/libffi/libffi/releases/download/v3.5.2/libffi-3.5.2.tar.gz
        sha256: #{OLD_SHA256}
      agp: 9.4.1
      gradle:
        version: 9.8.2
        url: https://services.gradle.org/distributions/gradle-9.8.2-bin.zip
        sha256: 21bd5da2de49b642904077f38c0efdc7778e92b3ed0889392dca61b97e389607
        wrapper_sha256: 3b8a25775a69158b5ad2b1d17a80a88dc7b40a352a73eb27d06c612a7ce68e98
    musl-ruby:
      libffi:
        version: 3.5.2
        url: https://github.com/libffi/libffi/releases/download/v3.5.2/libffi-3.5.2.tar.gz
        sha256: #{OLD_SHA256}
      ca-certificates:
        version: cacert-2026-03-19
        url: https://curl.se/ca/cacert-2026-03-19.pem
        sha256: b6e66569cc3d438dd5abe514d0df50005d570bfc96c14dca8f768d020cb96171
    other:
      version: 3.5.2
  YAML

  LICENSES = <<~YAML
    components:
      - id: libffi
        name: libffi, as rv-ruby compiles it
        version: 3.5.2
        evidence: "3.5.2\\0"
        platforms: [x86_64-linux]

      - id: libffi-musl
        name: libffi, as Outfit compiles it
        version: 3.5.2
        download: https://github.com/libffi/libffi/releases/download/v3.5.2/libffi-3.5.2.tar.gz
        evidence: "3.5.2\\0"
  YAML

  CHANGELOG = <<~MARKDOWN
    # Changelog

    ## [Unreleased]

    ### Fixed

    - Something.

    ## [0.17.0] - 2026-11-22
  MARKDOWN

  # Serves each URL the body a test gives it, and the SHA-256 of each
  # URL it is asked to download.
  class Answers
    attr_reader :downloaded

    def initialize(bodies, sums = {})
      @bodies = bodies
      @sums = sums
      @downloaded = []
    end

    def call(url) = @bodies.fetch(url)

    # An MSYS2 database is given as the tar it unpacks to.
    def zstd(url) = call(url)

    def sha256(url)
      @downloaded << url
      @sums.fetch(url)
    end
  end

  def libffi_releases(digest: "sha256:#{LIBFFI_381_SHA256}")
    JSON.generate([{ "tag_name" => "v3.8.1", "assets" => [{ "browser_download_url" => LIBFFI_381, "digest" => digest }] }])
  end

  # An upstream of no pin of Outfit's, the Android Gradle plugin's, whose
  # recorded answers keep the watch's and the move's reading of a Maven
  # repository's metadata, and of a plain value pin, under test.
  AGP = {
    "pins" => ["mobile.agp"],
    "page" => "https://dl.google.com/android/maven2/com/android/tools/build/gradle/maven-metadata.xml",
    "pattern" => "<version>(?<version>[^<]+)</version>",
    "names" => ["Android Gradle plugin", "AGP"],
  }.freeze

  def entries
    YAML.safe_load_file(File.join(ROOT, "inputs/upstreams.yml")).fetch("watched")
  end

  def checkout(files = {})
    Dir.mktmpdir do |root|
      { "inputs/sources.yml" => SOURCES, "inputs/licenses.yml" => LICENSES, "CHANGELOG.md" => CHANGELOG }.merge(files).each do |path, text|
        FileUtils.mkdir_p(File.dirname(File.join(root, path)))
        File.write(File.join(root, path), text)
      end
      yield root
    end
  end

  def finding(name, current, newer) = { "name" => name, "status" => "newer", "current" => current, "newer" => newer }

  # The pins and entries the small checkout has, in place of the
  # repository's.
  SMALL = { "libffi" => { "licenses" => ["libffi-musl"] }, "ca-certificates" => { "pins" => ["musl-ruby.ca-certificates"] } }.freeze

  def mover(root, answers, overrides = {})
    changes = SMALL.merge(overrides)
    PinMove.new(root, entries.merge(changes) { |_, entry, change| entry.merge(change) }, answers, changelog: "CHANGELOG.md")
  end

  def test_a_move_rewrites_each_pin_its_licenses_and_the_changelog_from_githubs_digest
    checkout do |root|
      move = mover(root, Answers.new(LIBFFI => libffi_releases))
      changed = move.call(finding("libffi", "3.5.2", "3.8.1"))
      move.save
      sources = File.read(File.join(root, "inputs/sources.yml"))

      assert_equal %w[inputs/sources.yml inputs/licenses.yml CHANGELOG.md], changed.keys
      assert_equal 2, sources.scan("version: 3.8.1\n").size
      assert_equal 2, sources.scan("url: #{LIBFFI_381}\n").size
      assert_equal 2, sources.scan("sha256: #{LIBFFI_381_SHA256}\n").size
      assert_includes sources, "  # libffi, for fiddle.\n"
      assert_includes sources, "other:\n  version: 3.5.2\n"
      licenses = File.read(File.join(root, "inputs/licenses.yml"))

      assert_includes licenses, "as rv-ruby compiles it\n    version: 3.5.2\n    evidence: \"3.5.2\\0\""
      assert_includes licenses, "    version: 3.8.1\n    download: #{LIBFFI_381}\n    evidence: \"3.8.1\\0\""
      assert_includes File.read(File.join(root, "CHANGELOG.md")), "## [Unreleased]\n\n### Changed\n\n- libffi 3.8.1, from 3.5.2.\n\n### Fixed\n"
    end
  end

  # A pin's mirrors serve the file its URL does, so they move with it.
  def test_a_move_rewrites_a_pins_mirrors_with_its_url
    mirrored = SOURCES.sub("url: https://github.com/libffi", "mirrors: [https://mirror.example.com/libffi-3.5.2.tar.gz]\n    url: https://github.com/libffi")
    checkout("inputs/sources.yml" => mirrored) do |root|
      move = mover(root, Answers.new(LIBFFI => libffi_releases))
      move.call(finding("libffi", "3.5.2", "3.8.1"))
      move.save

      assert_includes File.read(File.join(root, "inputs/sources.yml")), "mirrors: [https://mirror.example.com/libffi-3.8.1.tar.gz]\n"
    end
  end

  def test_a_mirror_that_does_not_name_the_version_stops_the_move
    mirrored = SOURCES.sub("url: https://github.com/libffi", "mirrors: [https://mirror.example.com/libffi.tar.gz]\n    url: https://github.com/libffi")
    checkout("inputs/sources.yml" => mirrored) do |root|
      error = assert_raises(PinMove::Error) { mover(root, Answers.new(LIBFFI => libffi_releases)).call(finding("libffi", "3.5.2", "3.8.1")) }

      assert_equal "https://mirror.example.com/libffi.tar.gz mirrors a file of 3.5.2 and does not name that version, so a move cannot know what it becomes", error.message
    end
  end

  # outfit-rb/build-tools' changelog is its callers', and records no move
  # of the pins in its inputs/.
  def test_a_move_given_no_changelog_records_the_move_in_none
    checkout do |root|
      move = PinMove.new(root, entries.merge(SMALL) { |_, entry, change| entry.merge(change) }, Answers.new(LIBFFI => libffi_releases))
      changed = move.call(finding("libffi", "3.5.2", "3.8.1"))
      move.save

      assert_equal %w[inputs/sources.yml inputs/licenses.yml], changed.keys
      assert_equal CHANGELOG, File.read(File.join(root, "CHANGELOG.md"))
    end
  end

  def test_a_version_with_a_comment_after_it_moves_and_keeps_the_comment
    sources = SOURCES.sub("version: 3.5.2\n", "version: 3.5.2 # libffi's own tag\n")
    checkout("inputs/sources.yml" => sources) do |root|
      move = mover(root, Answers.new(LIBFFI => libffi_releases))
      move.call(finding("libffi", "3.5.2", "3.8.1"))

      assert_includes move.read("inputs/sources.yml"), "  libffi:\n    version: 3.8.1 # libffi's own tag\n"
    end
  end

  def test_a_quoted_version_keeps_its_quotes
    old = "https://github.com/mstorsjo/llvm-mingw/releases/download/20261020/llvm-mingw-20261020-ucrt-ubuntu-22.04-x86_64.tar.xz"
    new = "https://github.com/mstorsjo/llvm-mingw/releases/download/20261117/llvm-mingw-20261117-ucrt-ubuntu-22.04-x86_64.tar.xz"
    sources = "llvm-mingw:\n  version: \"20261020\"\n  hosts:\n    x86_64-linux:\n      url: #{old}\n      sha256: #{'5c' * 32}\n"
    releases = JSON.generate([
{
"tag_name" => "20261117",
"assets" => [
{
"browser_download_url" => new,
"digest" => "sha256:e7a15a49a2ea95e9f3d8a9d0cfabe5052a4b10fb4777cc54de5a8c27b64bb701",
},
],
},
])
    checkout("inputs/sources.yml" => sources, "inputs/licenses.yml" => "  - id: compiler-rt\n    version: \"20261020\"\n") do |root|
      move = mover(root, Answers.new("https://api.github.com/repos/mstorsjo/llvm-mingw/releases?per_page=100" => releases))
      move.call(finding("llvm-mingw", "20261020", "20261117"))

      assert_equal "llvm-mingw:\n  version: \"20261117\"\n  hosts:\n    x86_64-linux:\n      url: #{new}\n" \
        "      sha256: e7a15a49a2ea95e9f3d8a9d0cfabe5052a4b10fb4777cc54de5a8c27b64bb701\n", move.read("inputs/sources.yml")
    end
  end

  def test_a_release_with_no_digest_is_downloaded_and_hashed
    checkout do |root|
      answers = Answers.new({ LIBFFI => libffi_releases(digest: nil) }, LIBFFI_381 => "ab" * 32)
      move = mover(root, answers)
      move.call(finding("libffi", "3.5.2", "3.8.1"))

      assert_equal [LIBFFI_381], answers.downloaded.uniq
      assert_equal 2, move.read("inputs/sources.yml").scan("sha256: #{'ab' * 32}\n").size
    end
  end

  def test_a_release_without_the_pinned_asset_moves_nothing
    checkout do |root|
      releases = JSON.generate([{ "tag_name" => "v3.8.1", "assets" => [] }])
      move = mover(root, Answers.new(LIBFFI => releases))
      error = assert_raises(PinMove::Error) { move.call(finding("libffi", "3.5.2", "3.8.1")) }

      assert_equal "#{LIBFFI} lists no asset #{LIBFFI_381}", error.message
      assert_equal SOURCES, move.read("inputs/sources.yml")
    end
  end

  def test_a_failed_move_leaves_what_an_earlier_one_wrote
    checkout do |root|
      move = mover(root, Answers.new(LIBFFI => libffi_releases), "zlib" => { "pins" => ["other"], "licenses" => ["zlib"] })
      move.call(finding("libffi", "3.5.2", "3.8.1"))
      after_libffi = move.texts.dup

      assert_raises(PinMove::Error) { move.call(finding("zlib", "3.5.2", "3.6.0")) }
      assert_equal after_libffi, move.texts
    end
  end

  # An upstream of no pin of Outfit's, curl's extracts of Mozilla's CA
  # certificates, whose moves keep under test a version named in a
  # pattern (current), a SHA-256 beside its file, and fixtures that hold
  # the pin's own file.
  CA_FIXTURE = "test/fixtures/cacert.pem"
  CURL = {
    "pins" => ["musl-ruby.ca-certificates"],
    "current" => '\Acacert-(?<version>\d{4}-\d{2}-\d{2})\z',
    "page" => "https://curl.se/docs/caextract.html",
    "pattern" => 'cacert-(?<version>\d{4}-\d{2}-\d{2})\.pem',
    "names" => ["Mozilla's CA certificates", "cacert"],
    "checksum" => "beside",
    "fixtures" => [CA_FIXTURE],
    "licenses" => %w[ca-certificates ca-certificates-windows],
  }.freeze

  def curl_mover(root, answers) = PinMove.new(root, { "cacert" => CURL }, answers, changelog: "CHANGELOG.md")

  def test_a_pin_named_in_a_pattern_and_a_sha256_beside_its_file
    licenses = "components:\n  - id: ca-certificates\n    version: cacert-2026-03-19\n  - id: ca-certificates-windows\n    version: cacert-2026-03-19\n"
    checkout("inputs/licenses.yml" => licenses, CA_FIXTURE => "old\n") do |root|
      new_url = "https://curl.se/ca/cacert-2026-11-05.pem"
      sha256 = Digest::SHA256.hexdigest("new\n")
      move = curl_mover(root, Answers.new(new_url => "new\n", "#{new_url}.sha256" => "#{sha256}  cacert-2026-11-05.pem\n"))
      move.call(finding("cacert", "2026-03-19", "2026-11-05"))
      sources = move.read("inputs/sources.yml")

      assert_includes sources, "    version: cacert-2026-11-05\n    url: #{new_url}\n    sha256: #{sha256}\n"
      assert_includes move.read("inputs/licenses.yml"), "version: cacert-2026-11-05"
      assert_includes move.read("CHANGELOG.md"), "- Mozilla's CA certificates 2026-11-05, from 2026-03-19.\n"
    end
  end

  CA_LICENSES = <<~YAML
    components:
      - id: ca-certificates
        version: cacert-2026-03-19
        download: https://curl.se/ca/cacert-2026-03-19.pem
        files: ["{prefix}libexec/cert.pem"]
        sha256:
          "{prefix}libexec/cert.pem": b6e66569cc3d438dd5abe514d0df50005d570bfc96c14dca8f768d020cb96171
      - id: ca-certificates-windows
        version: cacert-2026-03-19
        download: https://curl.se/ca/cacert-2026-03-19.pem
        files: ["{prefix}libexec/cert.pem"]
        sha256:
          "{prefix}libexec/cert.pem": b6e66569cc3d438dd5abe514d0df50005d570bfc96c14dca8f768d020cb96171
  YAML

  # The audit tests write a CA bundle where a ruby holds
  # libexec/cert.pem, and the audit holds each to the SHA-256 its entry
  # pins, so the bundle they write moves with the pin.
  def test_a_move_of_the_ca_certificates_leaves_every_sha256_that_names_the_file_the_new_files
    bundle = "-----BEGIN CERTIFICATE-----\nnew\n-----END CERTIFICATE-----\n".b
    sha256 = Digest::SHA256.hexdigest(bundle)
    new_url = "https://curl.se/ca/cacert-2026-11-05.pem"
    checkout("inputs/licenses.yml" => CA_LICENSES, CA_FIXTURE => "old bundle\n") do |root|
      answers = Answers.new(new_url => bundle, "#{new_url}.sha256" => "#{sha256}  cacert-2026-11-05.pem\n")
      move = curl_mover(root, answers)
      changed = move.call(finding("cacert", "2026-03-19", "2026-11-05"))
      move.save
      pinned = YAML.safe_load_file(File.join(root, "inputs/sources.yml")).dig("musl-ruby", "ca-certificates", "sha256")
      entry = YAML.safe_load_file(File.join(root, "inputs/licenses.yml")).fetch("components").first

      assert_includes changed.keys, CA_FIXTURE
      assert_equal [sha256], [pinned, *entry.fetch("sha256").values, Digest::SHA256.file(File.join(root, CA_FIXTURE)).hexdigest].uniq
    end
  end

  def test_a_move_refuses_a_ca_bundle_whose_bytes_are_not_the_sha256_upstream_records_for_it
    new_url = "https://curl.se/ca/cacert-2026-11-05.pem"
    checkout("inputs/licenses.yml" => CA_LICENSES, CA_FIXTURE => "old bundle\n") do |root|
      answers = Answers.new(new_url => "other bytes\n", "#{new_url}.sha256" => "#{'cd' * 32}  cacert-2026-11-05.pem\n")
      move = curl_mover(root, answers)

      assert_raises(PinMove::Error) { move.call(finding("cacert", "2026-03-19", "2026-11-05")) }
      assert_empty move.texts
    end
  end

  # The audit tests write the fixture where a ruby holds its bundle, so
  # it has to be the bundle the license map records, made from the
  # crate the pins name.
  def test_the_ca_certificates_upstream_names_the_bundle_the_audit_tests_write_and_the_license_map_records_it
    entry = entries.fetch("ca-certificates")
    fixture = File.binread(File.join(ROOT, "test/fixtures/ca-bundle.pem"))
    pinned = YAML.safe_load_file(File.join(ROOT, "inputs/sources.yml")).dig("musl-ruby", "ca-certificates", "version")
    recorded = YAML.safe_load_file(File.join(ROOT, "inputs/licenses.yml")).fetch("components")
      .select { |component| entry.fetch("licenses").include?(component.fetch("id")) }.flat_map { |component| component.fetch("sha256").values }

    assert_equal ["test/fixtures/ca-bundle.pem"], entry.fetch("fixtures")
    assert_equal "ca-bundle", entry.fetch("made")
    assert_equal [Digest::SHA256.hexdigest(fixture)], recorded.uniq
    assert_includes fixture.lines.first(2).join, "from webpki-root-certs #{pinned},"
  end

  # crates.io's index of webpki-root-certs: a line of JSON for each
  # release, with the SHA-256 of its .crate (cksum), as crates.io serves
  # it, cut to the keys the watch and the move read.
  CRATES = "https://index.crates.io/we/bp/webpki-root-certs"
  CRATE_SOURCES = <<~YAML
    musl-ruby:
      ca-certificates:
        version: 1.0.0
        url: https://static.crates.io/crates/webpki-root-certs/webpki-root-certs-1.0.0.crate
        sha256: #{'c0' * 32}
  YAML
  CRATE = {
    "pins" => ["musl-ruby.ca-certificates"],
    "current" => nil,
    "page" => CRATES,
    "pattern" => '"vers":"(?<version>\\d+\\.\\d+\\.\\d+)"[^\\n]*"yanked":false',
    "checksum" => "listed",
    "digest" => '"vers":"{version}"[^\\n]*"cksum":"(?<sha256>\\h{64})"',
    "made" => nil,
    "fixtures" => [],
    "licenses" => nil,
  }.freeze

  def crates_index(sums)
    sums.map { |version, sha256| "{\"name\":\"webpki-root-certs\",\"vers\":\"#{version}\",\"deps\":[],\"cksum\":\"#{sha256}\",\"features\":{},\"yanked\":false}\n" }.join
  end

  # A listing with each release's SHA-256 beside its version, as
  # crates.io's index has the SHA-256 of each crate, is upstream's own
  # record, so the move takes it from there, and downloads nothing.
  def test_a_move_takes_the_sha256_beside_the_new_release_in_the_listing
    answers = Answers.new(CRATES => crates_index("1.0.0" => "c0" * 32, "1.0.1" => "c1" * 32, "1.0.10" => "ca" * 32))
    checkout("inputs/sources.yml" => CRATE_SOURCES) do |root|
      move = mover(root, answers, "ca-certificates" => CRATE)
      move.call(finding("ca-certificates", "1.0.0", "1.0.1"))

      assert_equal CRATE_SOURCES.gsub("1.0.0", "1.0.1").sub("c0" * 32, "c1" * 32), move.read("inputs/sources.yml")
      assert_empty answers.downloaded
    end
  end

  def test_a_move_whose_listing_lists_no_sha256_for_the_new_release_stops
    checkout("inputs/sources.yml" => CRATE_SOURCES) do |root|
      move = mover(root, Answers.new(CRATES => crates_index("1.0.0" => "c0" * 32)), "ca-certificates" => CRATE)
      error = assert_raises(PinMove::Error) { move.call(finding("ca-certificates", "1.0.0", "1.0.1")) }

      assert_equal "#{CRATES} lists no SHA-256 for 1.0.1", error.message
    end
  end

  # Runs the move of a pin of Ruby from 9.1.0 to 9.1.1, by a list that has
  # +sha256+ beside each archive of 9.1.1, and then the check the pin watch
  # makes of the move (PinCheck), which downloads the tarball from a
  # server that serves +tarball+; and gives the block the move and what the
  # check finds wrong.
  def ruby_moved(sha256, tarball)
    entry = entries.fetch("ruby").except("licenses", "evidence")
    server = LoopbackServer.new("/ruby-9.1.1.tar.gz" => [200, {}, tarball])
    list = "- version: 9.1.1\n  url:\n    gz: #{server.url('/ruby-9.1.1.tar.gz')}\n"
    list += "  sha256:\n    zip: #{'e' * 64}\n    gz: #{sha256}\n    xz: #{'f' * 64}\n" if sha256
    checkout("inputs/sources.yml" => "ruby:\n  version: 9.1.0\n  url: #{server.url('/ruby-9.1.0.tar.gz')}\n  sha256: #{'d' * 64}\n") do |root|
      move = PinMove.new(root, { "ruby" => entry }, Answers.new(entry.fetch("ruby-releases") => list))
      before = PinCheck::PATHS.to_h { |path| [path, move.read(path)] }
      move.call(finding("ruby", "9.1.0", "9.1.1"))
      after = PinCheck::PATHS.to_h { |path| [path, move.read(path)] }
      problems = nil
      capture_io { problems = PinCheck.new(before:, after:, entry:, cache: DownloadCache.new(File.join(root, "downloads"))).problems("9.1.1") }
      yield move, problems
    end
  ensure
    server&.stop
  end

  def test_a_move_of_ruby_takes_the_sha256_rubys_list_gives_its_tarball
    sha256 = Digest::SHA256.hexdigest("the tarball")
    ruby_moved(sha256, "the tarball") do |move, problems|
      assert_equal ["9.1.1", sha256], YAML.safe_load(move.read("inputs/sources.yml")).fetch("ruby").values_at("version", "sha256")
      assert_empty problems
    end
  end

  def test_a_move_of_ruby_fails_when_its_tarball_is_not_the_one_rubys_list_gives
    ruby_moved(Digest::SHA256.hexdigest("the tarball"), "another tarball") do |_, problems|
      assert_equal 1, problems.size
      assert_match(%r{/ruby-9\.1\.1\.tar\.gz is not the file whose SHA-256 the pin records as #{Digest::SHA256.hexdigest('the tarball')}}, problems.first)
    end
  end

  def test_a_move_of_ruby_stops_when_rubys_list_gives_its_tarball_no_sha256
    error = assert_raises(PinMove::Error) { ruby_moved(nil, "the tarball") }

    assert_equal "#{entries.fetch('ruby').fetch('ruby-releases')} lists no SHA-256 for 9.1.1", error.message
  end

  CRATE_LICENSES = <<~YAML
    components:
      - id: ca-certificates
        version: 1.0.0
        download: https://static.crates.io/crates/webpki-root-certs/webpki-root-certs-1.0.0.crate
        files: ["{prefix}libexec/cert.pem"]
        sha256:
          "{prefix}libexec/cert.pem": #{'b0' * 32}
      - id: ca-certificates-windows
        version: 1.0.0
        download: https://static.crates.io/crates/webpki-root-certs/webpki-root-certs-1.0.0.crate
        files: ["{prefix}lib/ruby/{abi}/etc/ssl/cert.pem"]
        sha256:
          "{prefix}lib/ruby/{abi}/etc/ssl/cert.pem": #{'10' * 32}
  YAML
  CRATE_FIXTURE = "test/fixtures/ca-bundle.pem"

  # A ruby holds the bundle made from the crate (RubyBuilder::CaBundle),
  # not the crate, so the SHA-256 the license map records for each
  # ruby's file, and the fixture the audit tests write there, are the
  # bundle's. A SHA-256 of digits alone, which YAML reads as a number,
  # moves as the text it is.
  def test_a_move_of_a_pin_whose_file_a_ruby_makes_leaves_each_sha256_and_fixture_those_of_what_it_makes
    crate = WebpkiCrates.crate("1.0.1", { "Example Root CA" => WebpkiCrates.certificate("Example Root CA") })
    url = "https://static.crates.io/crates/webpki-root-certs/webpki-root-certs-1.0.1.crate"
    answers = Answers.new(CRATES => crates_index("1.0.0" => "c0" * 32, "1.0.1" => Digest::SHA256.hexdigest(crate)), url => crate)
    checkout("inputs/sources.yml" => CRATE_SOURCES, "inputs/licenses.yml" => CRATE_LICENSES, CRATE_FIXTURE => "old bundle\n") do |root|
      entry = CRATE.merge("made" => "ca-bundle", "fixtures" => [CRATE_FIXTURE], "licenses" => %w[ca-certificates ca-certificates-windows])
      move = mover(root, answers, "ca-certificates" => entry)
      move.call(finding("ca-certificates", "1.0.0", "1.0.1"))
      bundle = RubyBuilder::CaBundle.pem(crate)

      assert_equal CRATE_LICENSES.gsub("1.0.0", "1.0.1").gsub(/(?:b0|10){32}/, Digest::SHA256.hexdigest(bundle)), move.read("inputs/licenses.yml")
      assert_equal bundle, move.read(CRATE_FIXTURE)
    end
  end

  # A caller holds none of build-tools' fixtures (PinWatch.calling), and
  # its license map still records what each ruby holds.
  def test_a_callers_move_of_a_pin_whose_file_a_ruby_makes_needs_no_fixture
    crate = WebpkiCrates.crate("1.0.1", { "Example Root CA" => WebpkiCrates.certificate("Example Root CA") })
    url = "https://static.crates.io/crates/webpki-root-certs/webpki-root-certs-1.0.1.crate"
    answers = Answers.new(CRATES => crates_index("1.0.1" => Digest::SHA256.hexdigest(crate)), url => crate)
    checkout("inputs/sources.yml" => CRATE_SOURCES, "inputs/licenses.yml" => CRATE_LICENSES) do |root|
      entry = PinWatch.calling(CRATE.merge("made" => "ca-bundle", "fixtures" => [CRATE_FIXTURE], "licenses" => ["ca-certificates"]), PinWatch.license_map(root))
      move = PinMove.new(root, { "ca-certificates" => entry }, answers)
      changed = move.call(finding("ca-certificates", "1.0.0", "1.0.1"))

      assert_equal %w[inputs/licenses.yml inputs/sources.yml], changed.keys.sort
      assert_includes move.read("inputs/licenses.yml"), "\"{prefix}libexec/cert.pem\": #{Digest::SHA256.hexdigest(RubyBuilder::CaBundle.pem(crate))}\n"
    end
  end

  def test_a_move_refuses_a_file_to_make_from_whose_bytes_are_not_the_sha256_upstream_records
    url = "https://static.crates.io/crates/webpki-root-certs/webpki-root-certs-1.0.1.crate"
    answers = Answers.new(CRATES => crates_index("1.0.1" => "c1" * 32), url => "other bytes")
    checkout("inputs/sources.yml" => CRATE_SOURCES, "inputs/licenses.yml" => CRATE_LICENSES) do |root|
      move = mover(root, answers, "ca-certificates" => CRATE.merge("made" => "ca-bundle", "licenses" => ["ca-certificates"]))

      assert_raises(PinMove::Error) { move.call(finding("ca-certificates", "1.0.0", "1.0.1")) }
      assert_empty move.texts
    end
  end

  def test_a_plain_value_pin_and_a_file_whose_pattern_no_longer_matches
    path = "tasks/android_project.rb"
    also = { "agp" => AGP.merge("also" => { path => ['AGP = "(?<version>[^"]+)"'] }) }
    checkout(path => "      AGP = \"9.4.1\"\n") do |root|
      move = mover(root, Answers.new({}), also)
      move.call(finding("agp", "9.4.1", "9.5.2"))

      assert_includes move.read("inputs/sources.yml"), "  agp: 9.5.2\n"
      assert_equal "      AGP = \"9.5.2\"\n", move.read(path)
    end
    checkout(path => "      AGP = \"9.3.0\"\n") do |root|
      error = assert_raises(PinMove::Error) { mover(root, Answers.new({}), also).call(finding("agp", "9.4.1", "9.5.2")) }

      assert_match(/\A#{path} has nothing .* matches with 9\.4\.1\z/, error.message)
    end
  end

  def test_an_alpine_package_moves_to_the_version_its_branch_serves_and_alone
    sources = "#{SOURCES}alpine-packages:\n  gcc: 15.2.0-r5\n  glib: 2.88.4-r0\n  glib-dev: 2.88.4-r0\n"
    checkout("inputs/sources.yml" => sources, "inputs/upstreams.yml" => File.read(File.join(ROOT, "inputs/upstreams.yml"))) do |root|
      move = PinMove.load(root, Answers.new({}), changelog: "CHANGELOG.md")
      changed = move.call(finding("alpine-packages.glib", "2.88.4-r0", "2.88.5-r0"))

      assert_equal ["inputs/sources.yml"], changed.keys, "no Alpine package ships, so CHANGELOG.md stays"
      assert_equal sources.sub("glib: 2.88.4-r0", "glib: 2.88.5-r0"), move.read("inputs/sources.yml")
      assert_equal "chore: move Alpine's glib to 2.88.5-r0", move.message(finding("alpine-packages.glib", "2.88.4-r0", "2.88.5-r0")).lines.first.chomp
    end
  end

  ALPINE_LICENSES = <<~YAML
    components:
      - id: gcc-runtime-musl
        version: 15.2.0
        evidence: "GCC: (Alpine 15.2.0) 15.2.0"

      - id: rust-std-musl
        version: 1.96.1
        download: https://github.com/rust-lang/rust/tree/1.96.1
        evidence: /rustc/31fca3adb283cc9dfd56b49cdee9a96eb9c96ffd/

      - id: rust-crates-musl
        version: 1.96.1
        evidence: /rustc/31fca3adb283cc9dfd56b49cdee9a96eb9c96ffd/
  YAML

  def alpine_checkout(&)
    sources = "#{SOURCES}alpine-packages:\n  gcc: 15.2.0-r5\n  rust: 1.96.1-r0\n"
    checkout("inputs/sources.yml" => sources, "inputs/licenses.yml" => ALPINE_LICENSES,
      "inputs/upstreams.yml" => File.read(File.join(ROOT, "inputs/upstreams.yml")), &)
  end

  # GCC's libgcc is compiled into the musl rubies, so its move
  # rewrites what the license map says of it, by
  # GCC's own version, and is a change an app's developer reads of.
  def test_an_alpine_package_that_ships_moves_its_licenses_and_the_changelog
    alpine_checkout do |root|
      move = PinMove.load(root, Answers.new({}), changelog: "CHANGELOG.md")
      changed = move.call(finding("alpine-packages.gcc", "15.2.0-r5", "15.3.0-r0"))

      assert_equal %w[CHANGELOG.md inputs/licenses.yml inputs/sources.yml], changed.keys.sort
      assert_equal ALPINE_LICENSES.gsub("15.2.0", "15.3.0"), move.read("inputs/licenses.yml")
      assert_includes move.read("CHANGELOG.md"), "- Alpine's gcc 15.3.0-r0, from 15.2.0-r5.\n"
    end
  end

  # Rust's standard library carries the paths of the commit it was built
  # from, which the license audit finds, and Rust's manifest of each
  # release names.
  def test_a_move_takes_the_evidence_each_release_s_record_gives
    manifest = -> (version, commit) { "[pkg.rustc]\nversion = \"#{version} (#{commit[0, 9]} 2026-06-30)\"\ngit_commit_hash = \"#{commit}\"\n" }
    old = "31fca3adb283cc9dfd56b49cdee9a96eb9c96ffd"
    new = "20ddd01716a87c0fcf06ae4752d85a4abc15bcdf"
    answers = Answers.new(
      "https://static.rust-lang.org/dist/channel-rust-1.96.1.toml" => manifest.call("1.96.1", old),
      "https://static.rust-lang.org/dist/channel-rust-1.100.1.toml" => manifest.call("1.100.1", new)
    )
    alpine_checkout do |root|
      move = PinMove.load(root, answers)
      move.call(finding("alpine-packages.rust", "1.96.1-r0", "1.100.1-r0"))

      assert_equal ALPINE_LICENSES.gsub("1.96.1", "1.100.1").gsub(old, new), move.read("inputs/licenses.yml")
    end
  end

  RUST_SOURCES = <<~YAML
    ruby-build:
      rust:
        version: 1.99.1
        src:
          url: https://static.rust-lang.org/dist/rust-src-1.99.1.tar.gz
          sha256: #{'a5' * 32}
        platforms:
          arm64-darwin:
            rustc:
              url: https://static.rust-lang.org/dist/rustc-1.99.1-aarch64-apple-darwin.tar.xz
              sha256: #{'a1' * 32}
            rust-std:
              url: https://static.rust-lang.org/dist/rust-std-1.99.1-aarch64-apple-darwin.tar.xz
              sha256: #{'a2' * 32}
  YAML

  RUST_LICENSES = <<~YAML
    components:
      - id: rust-std-macos-linux
        version: 1.99.1
        download: https://github.com/rust-lang/rust/tree/1.99.1
        evidence: /rustc/58cf8f9c35b355199727627d07ae34a4e2846d67/

      - id: rust-std-android
        version: 1.99.1
        download: https://github.com/rust-lang/rust/tree/1.99.1
        evidence: /rustc/58cf8f9c35b355199727627d07ae34a4e2846d67/library/core/src/panicking.rs

      - id: rust-crates-macos-linux
        version: 1.99.1
        evidence: /rustc/58cf8f9c35b355199727627d07ae34a4e2846d67/

      - id: rust-crates-android
        version: 1.99.1
        evidence: /rustc/58cf8f9c35b355199727627d07ae34a4e2846d67/
  YAML

  # A license map that lists the Rust of the Windows rubies too, as
  # build-tools' own does and a caller's may not.
  RUST_LICENSES_WITH_WINDOWS = <<~YAML
    #{RUST_LICENSES}
      - id: rust-std-windows
        version: 1.99.1
        download: https://github.com/rust-lang/rust/tree/1.99.1
        evidence: /rustc/58cf8f9c35b355199727627d07ae34a4e2846d67/

      - id: rust-crates-windows
        version: 1.99.1
        evidence: /rustc/58cf8f9c35b355199727627d07ae34a4e2846d67/
  YAML

  RUST_FILES = {
    "mise.toml" => "# (channel-rust-1.99.1.toml).\nrust = { version = \"1.99.1\", profile = \"minimal\", os = [\"linux\", \"macos\"] }\n",
  }.freeze

  # Rust compiles YJIT and ZJIT into the rubies' Ruby with its standard
  # library, and mise.toml's Rust builds the Android ruby's, so the
  # two move together, with the commit the license audit finds in the
  # standard library's paths and the SHA-256 Rust publishes beside each
  # tarball.
  def test_rust_moves_with_mise_toml_s_rust_and_the_commit_its_paths_name
    manifest = -> (version, commit) { "[pkg.rustc]\nversion = \"#{version} (#{commit[0, 9]} 2026-11-25)\"\ngit_commit_hash = \"#{commit}\"\n" }
    dist = "https://static.rust-lang.org/dist"
    answers = Answers.new(
      "#{dist}/channel-rust-1.99.1.toml" => manifest.call("1.99.1", "58cf8f9c35b355199727627d07ae34a4e2846d67"),
      "#{dist}/channel-rust-1.100.1.toml" => manifest.call("1.100.1", "20ddd01716a87c0fcf06ae4752d85a4abc15bcdf"),
      "#{dist}/rustc-1.100.1-aarch64-apple-darwin.tar.xz.sha256" => "#{'a3' * 32}  rustc-1.100.1-aarch64-apple-darwin.tar.xz\n",
      "#{dist}/rust-std-1.100.1-aarch64-apple-darwin.tar.xz.sha256" => "#{'a4' * 32}  rust-std-1.100.1-aarch64-apple-darwin.tar.xz\n",
      "#{dist}/rust-src-1.100.1.tar.gz.sha256" => "#{'a6' * 32}  rust-src-1.100.1.tar.gz\n"
    )
    checkout(RUST_FILES.merge("inputs/sources.yml" => RUST_SOURCES, "inputs/licenses.yml" => RUST_LICENSES_WITH_WINDOWS)) do |root|
      move = PinMove.new(root, entries, answers, changelog: "CHANGELOG.md")
      changed = move.call(finding("rust", "1.99.1", "1.100.1"))

      assert_equal RUST_SOURCES.gsub("1.99.1", "1.100.1").sub("a1" * 32, "a3" * 32).sub("a2" * 32, "a4" * 32).sub("a5" * 32, "a6" * 32), move.read("inputs/sources.yml")
      assert_equal RUST_LICENSES_WITH_WINDOWS.gsub("1.99.1", "1.100.1").gsub("58cf8f9c35b355199727627d07ae34a4e2846d67", "20ddd01716a87c0fcf06ae4752d85a4abc15bcdf"),
        move.read("inputs/licenses.yml")
      RUST_FILES.each { |path, text| assert_equal text.gsub("1.99.1", "1.100.1"), move.read(path), path }
      assert_includes changed.fetch("CHANGELOG.md"), "- Rust 1.100.1, from 1.99.1.\n"
      assert_empty answers.downloaded, "each SHA-256 is the one Rust publishes beside its tarball"
    end
  end

  # A calling repository holds its pins, their license map, and its
  # changelog, and none of outfit-rb/build-tools' own files that name a
  # pin's version beside them, such as mise.toml's Rust, so its move
  # leaves those to build-tools' own.
  def test_a_move_of_a_calling_repositorys_pins_writes_none_of_build_tools_own_files
    manifest = -> (version, commit) { "[pkg.rustc]\nversion = \"#{version} (#{commit[0, 9]} 2026-11-25)\"\ngit_commit_hash = \"#{commit}\"\n" }
    dist = "https://static.rust-lang.org/dist"
    answers = Answers.new(
      "#{dist}/channel-rust-1.99.1.toml" => manifest.call("1.99.1", "58cf8f9c35b355199727627d07ae34a4e2846d67"),
      "#{dist}/channel-rust-1.100.1.toml" => manifest.call("1.100.1", "20ddd01716a87c0fcf06ae4752d85a4abc15bcdf"),
      "#{dist}/rustc-1.100.1-aarch64-apple-darwin.tar.xz.sha256" => "#{'a3' * 32}  rustc-1.100.1-aarch64-apple-darwin.tar.xz\n",
      "#{dist}/rust-std-1.100.1-aarch64-apple-darwin.tar.xz.sha256" => "#{'a4' * 32}  rust-std-1.100.1-aarch64-apple-darwin.tar.xz\n",
      "#{dist}/rust-src-1.100.1.tar.gz.sha256" => "#{'a6' * 32}  rust-src-1.100.1.tar.gz\n"
    )
    checkout("inputs/sources.yml" => "#{RUST_SOURCES}alpine-packages: {}\n", "inputs/licenses.yml" => RUST_LICENSES) do |root|
      move = PinMove.load(root, answers, changelog: "CHANGELOG.md", tools: ROOT)
      changed = move.call(finding("rust", "1.99.1", "1.100.1"))

      assert_equal %w[CHANGELOG.md inputs/licenses.yml inputs/sources.yml], changed.keys.sort
      assert_includes move.read("inputs/sources.yml"), "rustc-1.100.1-aarch64-apple-darwin.tar.xz\n          sha256: #{'a3' * 32}"
    end
  end

  # A release of build-tools can list an entry of the license map that a
  # caller's rubies need no code of yet, as Rust's was for the Windows
  # rubies. The caller's map lacks it until its pins need it, and its pins
  # still move.
  def test_a_calling_repositorys_move_leaves_the_license_entries_its_map_lacks
    entry = {
      "pins" => ["musl-ruby.libffi"],
      "licenses" => %w[libffi-musl libffi-windows],
      "licensed" => { "zlib-msys2-dll" => "mingw-w64-zlib", "libunwind-windows" => "mingw-w64-libc++" },
      "release" => { "field" => "release", "licenses" => %w[compiler-rt-ndk zlib-msys2-dll] },
      "also" => { "mise.toml" => [] },
    }
    map = { "components" => [{ "id" => "libffi-musl" }, { "id" => "zlib-msys2-dll" }] }

    assert_equal({
      "pins" => ["musl-ruby.libffi"],
      "licenses" => ["libffi-musl"],
      "licensed" => { "zlib-msys2-dll" => "mingw-w64-zlib" },
      "release" => { "field" => "release", "licenses" => ["zlib-msys2-dll"] },
    }, PinWatch.calling(entry, map))
    assert_equal({ "pins" => ["agp"] }, PinWatch.calling({ "pins" => ["agp"] }, map))
  end

  MSYS2_SOURCES = <<~YAML
    msys2:
      packages:
        # The day the package databases were read.
        version: "2026-12-05"
        x64-mingw-ucrt:
          msys/x86_64/make-4.4.1-3-x86_64.pkg.tar.zst: {sha256: #{'a1' * 32}, signature: #{'b1' * 32}}
          mingw/ucrt64/mingw-w64-ucrt-x86_64-zlib-1.4-2-any.pkg.tar.zst: {sha256: #{'a2' * 32}, signature: #{'b2' * 32}}
        aarch64-mingw-ucrt:
          msys/x86_64/make-4.4.1-3-x86_64.pkg.tar.zst: {sha256: #{'a1' * 32}, signature: #{'b1' * 32}}
          mingw/clangarm64/mingw-w64-clang-aarch64-zlib-1.4-2-any.pkg.tar.zst: {sha256: #{'a3' * 32}, signature: #{'b3' * 32}}
  YAML

  MSYS2_LICENSES = <<~YAML
    components:
      - id: zlib-msys2-dll
        name: zlib (libz-1.dll), from MSYS2's zlib 1.4-2
        version: "1.4"
        download: https://repo.msys2.org/mingw/sources/mingw-w64-zlib-1.4-2.src.tar.zst
        evidence: "deflate 1.4 "
  YAML

  # The small checkout's license map describes MSYS2's zlib alone.
  MSYS2_ZLIB = { "msys2" => { "licensed" => { "zlib-msys2-dll" => "mingw-w64-zlib" } } }.freeze

  def msys2_answers(x64_zlib: "1.5-1", arm_zlib: "1.5-1")
    zlib = -> (prefix, version) { { name: "mingw-w64-#{prefix}-zlib", base: "mingw-w64-zlib", version:, sha256: "c#{version[0]}" * 32 } }
    bodies = {
      "https://repo.msys2.org/mingw/ucrt64/ucrt64.db" => Msys2Databases.tar(zlib.call("ucrt-x86_64", x64_zlib)),
      "https://repo.msys2.org/mingw/clangarm64/clangarm64.db" => Msys2Databases.tar(zlib.call("clang-aarch64", arm_zlib)),
      "https://repo.msys2.org/msys/x86_64/msys.db" => Msys2Databases.tar({ name: "make", version: "4.4.1-3", arch: "x86_64" }),
    }
    sums = { "ucrt64/mingw-w64-ucrt-x86_64" => ["d1", x64_zlib], "clangarm64/mingw-w64-clang-aarch64" => ["d2", arm_zlib] }.to_h do |path, (sum, version)|
      ["https://repo.msys2.org/mingw/#{path}-zlib-#{version}-any.pkg.tar.zst.sig", sum * 32]
    end
    Answers.new(bodies, sums)
  end

  # MSYS2's packages move as one set, to the builds its databases name,
  # each file by the SHA-256 its database records and its signature's,
  # downloaded and hashed; a package's license entry moves with it, by
  # its own version and its upstream's.
  def test_msys2_s_set_moves_as_one_with_the_license_entries_of_its_packages
    answers = msys2_answers
    checkout("inputs/sources.yml" => MSYS2_SOURCES, "inputs/licenses.yml" => MSYS2_LICENSES) do |root|
      move = mover(root, answers, MSYS2_ZLIB)
      changed = move.call(finding("msys2", "2026-12-05", "2026-12-08"))

      expected = MSYS2_SOURCES.sub("2026-12-05", "2026-12-08")
        .sub("ucrt64/mingw-w64-ucrt-x86_64-zlib-1.4-2-any.pkg.tar.zst: {sha256: #{'a2' * 32}, signature: #{'b2' * 32}}",
          "ucrt64/mingw-w64-ucrt-x86_64-zlib-1.5-1-any.pkg.tar.zst: {sha256: #{'c1' * 32}, signature: #{'d1' * 32}}")
        .sub("clangarm64/mingw-w64-clang-aarch64-zlib-1.4-2-any.pkg.tar.zst: {sha256: #{'a3' * 32}, signature: #{'b3' * 32}}",
          "clangarm64/mingw-w64-clang-aarch64-zlib-1.5-1-any.pkg.tar.zst: {sha256: #{'c1' * 32}, signature: #{'d2' * 32}}")
      assert_equal expected, move.read("inputs/sources.yml")
      assert_equal MSYS2_LICENSES.gsub("1.4-2", "1.5-1").gsub("1.4", "1.5"), move.read("inputs/licenses.yml")
      assert_includes changed.fetch("CHANGELOG.md"), "- MSYS2's packages 2026-12-08, from 2026-12-05.\n"
      assert_equal 2, answers.downloaded.size, "only the new packages' signatures are downloaded"
    end
  end

  # One license entry describes MSYS2's zlib on both platforms, so a set
  # whose two zlibs would differ moves nothing.
  def test_msys2_s_set_whose_platforms_would_differ_in_a_licensed_package_moves_nothing
    checkout("inputs/sources.yml" => MSYS2_SOURCES, "inputs/licenses.yml" => MSYS2_LICENSES) do |root|
      move = mover(root, msys2_answers(arm_zlib: "1.4-3"), MSYS2_ZLIB)

      error = assert_raises(PinMove::Error) { move.call(finding("msys2", "2026-12-05", "2026-12-08")) }
      assert_equal "MSYS2's mingw-w64-zlib would differ between platforms (1.5-1, 1.4-3), and zlib-msys2-dll describes it on all", error.message
      assert_equal MSYS2_SOURCES, move.read("inputs/sources.yml")
    end
  end

  IMAGES = <<~YAML
    manylinux:
      version: 2026.11.21-1
      images:
        x86_64-linux: quay.io/pypa/manylinux_2_28_x86_64:2026.11.21-1@sha256:#{'11' * 32}
        aarch64-linux: quay.io/pypa/manylinux_2_28_aarch64:2026.11.21-1@sha256:#{'22' * 32}
      perl-open:
        url: https://repo.almalinux.org/almalinux/8.10/AppStream/x86_64/os/Packages/perl-open-1.11-423.el8_10.1.noarch.rpm
        sha256: #{'33' * 32}
  YAML

  def quay_tag(arch, tag, digest)
    url = "https://quay.io/api/v1/repository/pypa/manylinux_2_28_#{arch}/tag/?specificTag=#{tag}&onlyActiveTags=true"
    { url => JSON.generate("tags" => [{ "name" => tag, "manifest_digest" => "sha256:#{digest}" }], "page" => 1) }
  end

  def test_an_image_moves_its_tag_and_each_digest_from_quays_record_of_that_tag
    checkout("inputs/sources.yml" => IMAGES) do |root|
      answers = Answers.new(quay_tag("x86_64", "2026.12.01-1", "44" * 32).merge(quay_tag("aarch64", "2026.12.01-1", "55" * 32)))
      move = mover(root, answers, "manylinux" => { "hold" => nil })
      move.call(finding("manylinux", "2026.11.21-1", "2026.12.01-1"))

      assert_equal IMAGES.gsub("2026.11.21-1", "2026.12.01-1").sub("11" * 32, "44" * 32).sub("22" * 32, "55" * 32), move.read("inputs/sources.yml")
      assert_empty answers.downloaded
    end
  end

  def test_an_image_whose_new_tag_quay_does_not_list_moves_nothing
    checkout("inputs/sources.yml" => IMAGES) do |root|
      empty = "https://quay.io/api/v1/repository/pypa/manylinux_2_28_aarch64/tag/?specificTag=2026.12.01-1&onlyActiveTags=true"
      answers = Answers.new(quay_tag("x86_64", "2026.12.01-1", "44" * 32).merge(empty => JSON.generate("tags" => [], "page" => 1)))
      move = mover(root, answers, "manylinux" => { "hold" => nil })
      error = assert_raises(PinMove::Error) { move.call(finding("manylinux", "2026.11.21-1", "2026.12.01-1")) }

      assert_equal "#{empty} lists no tag 2026.12.01-1", error.message
      assert_equal IMAGES, move.read("inputs/sources.yml")
    end
  end

  def test_an_image_on_a_registry_the_move_cannot_ask_stops_it
    sources = IMAGES.sub("quay.io/pypa/manylinux_2_28_aarch64", "ghcr.io/pypa/manylinux_2_28_aarch64")
    checkout("inputs/sources.yml" => sources) do |root|
      move = mover(root, Answers.new(quay_tag("x86_64", "2026.12.01-1", "44" * 32)), "manylinux" => { "hold" => nil })
      error = assert_raises(PinMove::Error) { move.call(finding("manylinux", "2026.11.21-1", "2026.12.01-1")) }

      assert_match(%r{\Aghcr\.io/pypa/manylinux_2_28_aarch64 is on no registry the move can ask for a digest}, error.message)
    end
  end

  HUB_IMAGES = <<~YAML
    images:
      alpine:
        version: 3.24.3
        image: alpine:3.24.3@sha256:#{'66' * 32}
      debian-trixie-slim:
        version: "2026-11-17"
        image: debian:trixie-slim@sha256:#{'77' * 32}
  YAML

  def hub_tag(repository, tag, digest)
    { "https://hub.docker.com/v2/namespaces/library/repositories/#{repository}/tags/#{tag}" => JSON.generate("name" => tag, "digest" => "sha256:#{digest}") }
  end

  def hub_entries
    listed = { "page" => "https://hub.docker.com/", "pattern" => "(?<version>.)", "ships" => false }
    { "alpine" => listed.merge("pins" => ["images.alpine"]), "debian-trixie-slim" => listed.merge("pins" => ["images.debian-trixie-slim"]) }
  end

  def test_an_image_on_docker_hub_moves_its_tag_and_its_digest_from_hubs_record_of_that_tag
    checkout("inputs/sources.yml" => HUB_IMAGES) do |root|
      answers = Answers.new(hub_tag("alpine", "3.24.4", "88" * 32))
      move = mover(root, answers, hub_entries)
      changed = move.call(finding("alpine", "3.24.3", "3.24.4"))

      assert_equal HUB_IMAGES.gsub("3.24.3", "3.24.4").sub("66" * 32, "88" * 32), move.read("inputs/sources.yml")
      assert_equal ["inputs/sources.yml"], changed.keys
    end
  end

  def test_an_image_under_a_tag_that_moves_takes_the_digest_the_tag_names_now
    checkout("inputs/sources.yml" => HUB_IMAGES) do |root|
      move = mover(root, Answers.new(hub_tag("debian", "trixie-slim", "99" * 32)), hub_entries)
      move.call(finding("debian-trixie-slim", "2026-11-17", "2026-12-01"))

      assert_equal HUB_IMAGES.sub("2026-11-17", "2026-12-01").sub("77" * 32, "99" * 32), move.read("inputs/sources.yml")
    end
  end

  def test_a_key_beside_the_url_that_the_move_cannot_know_stops_it
    sources = SOURCES.sub("version: 3.5.2\n    url:", "version: 3.5.2\n    file_sha256: 00\n    url:")
    checkout("inputs/sources.yml" => sources) do |root|
      error = assert_raises(PinMove::Error) { mover(root, Answers.new(LIBFFI => libffi_releases)).call(finding("libffi", "3.5.2", "3.8.1")) }

      assert_match(/stands beside file_sha256, which a move cannot know\z/, error.message)
    end
  end

  NDK_LISTING = <<~XML
    <remotePackage path="ndk;31.0.2">
      <revision><major>31</major><minor>0</minor><micro>2</micro></revision>
      <channelRef ref="channel-0"/>
      <archives><archive><complete><url>android-ndk-r31-darwin.zip</url></complete></archive>
      <archive><complete><url>android-ndk-r31-linux.zip</url></complete></archive></archives>
    </remotePackage>
    <remotePackage path="ndk;31.0.1">
      <revision><major>31</major><minor>0</minor><micro>1</micro><preview>1</preview></revision>
      <channelRef ref="channel-0"/>
      <archives><archive><complete><url>android-ndk-r31-beta1-linux.zip</url></complete></archive></archives>
    </remotePackage>
  XML

  def test_the_ndk_moves_its_revision_and_the_release_name_its_listing_gives
    old = "https://dl.google.com/android/repository/android-ndk-r30-linux.zip"
    new = "https://dl.google.com/android/repository/android-ndk-r31-linux.zip"
    sources = "mobile:\n  ndk:\n    version: r30\n    revision: 30.0.16248370\n    hosts:\n      x86_64-linux:\n        url: #{old}\n        sha256: #{OLD_SHA256}\n"
    files = {
"inputs/sources.yml" => sources,
"inputs/licenses.yml" => "components:\n  - id: compiler-rt-ndk\n    version: r30\n  - id: bionic-startup\n    version: r30\n",
"ndk.rb" => "RECOMMENDED = \"30.0.16248370\"\n",
}
    checkout(files) do |root|
      entry = entries.fetch("ndk")
      move = mover(root, Answers.new({ entry.fetch("page") => NDK_LISTING }, new => "ab" * 32),
        "ndk" => { "also" => { "ndk.rb" => ['RECOMMENDED = "(?<version>[^"]+)"'] } })
      watched = PinWatch.new(sources: YAML.safe_load(sources), upstreams: [PinWatch::Upstream.from("ndk", entry)], unwatched: {})

      assert_equal "31.0.2", watched.run(Answers.new(entry.fetch("page") => NDK_LISTING)).first.newer, "a preview is not the NDK's next version"
      move.call(finding("ndk", "30.0.16248370", "31.0.2"))

      assert_equal "mobile:\n  ndk:\n    version: r31\n    revision: 31.0.2\n    hosts:\n      x86_64-linux:\n        url: #{new}\n        sha256: #{'ab' * 32}\n",
        move.read("inputs/sources.yml")
      assert_equal "RECOMMENDED = \"31.0.2\"\n", move.read("ndk.rb")
      assert_equal 2, move.read("inputs/licenses.yml").scan("version: r31\n").size
      assert_includes move.read("CHANGELOG.md"), "- NDK r31, from r30.\n"
    end
  end

  # The NDK's release r31 has more than one revision, and a move to a
  # newer revision of the release the pin names moves the revision alone.
  def test_the_ndk_moves_to_a_newer_revision_of_the_release_it_names_and_leaves_that_release_s_files
    url = "https://dl.google.com/android/repository/android-ndk-r31-linux.zip"
    sources = "mobile:\n  ndk:\n    version: r31\n    revision: 31.0.1\n    hosts:\n      x86_64-linux:\n        url: #{url}\n        sha256: #{OLD_SHA256}\n"
    checkout("inputs/sources.yml" => sources) do |root|
      entry = entries.fetch("ndk")
      move = mover(root, Answers.new({ entry.fetch("page") => NDK_LISTING }, url => OLD_SHA256), "ndk" => {})
      changed = move.call(finding("ndk", "31.0.1", "31.0.2"))

      assert_equal sources.sub("31.0.1", "31.0.2"), move.read("inputs/sources.yml")
      assert_equal %w[inputs/sources.yml CHANGELOG.md], changed.keys
    end
  end

  def test_a_held_upstream_is_refused_with_its_reason
    checkout do |root|
      move = mover(root, Answers.new({}), "ruby" => { "pins" => ["ruby"], "hold" => "A person takes this step." })
      error = assert_raises(PinMove::Error) { move.call(finding("ruby", "4.1.0-preview1", "4.1.0-preview2")) }

      assert_equal "ruby is held: A person takes this step.", error.message[/\A[^\n]*/]
      assert_includes move.movable, "libffi"
      refute_includes move.movable, "ruby"
    end
  end

  def test_a_second_move_before_a_release_keeps_the_version_the_changelog_moved_from
    checkout do |root|
      move = mover(root, Answers.new({}), "agp" => AGP)
      move.call(finding("agp", "9.4.1", "9.5.0"))
      move.call(finding("agp", "9.5.0", "9.5.2"))

      assert_equal 1, move.read("CHANGELOG.md").scan("Android Gradle plugin").size
      assert_includes move.read("CHANGELOG.md"), "- Android Gradle plugin 9.5.2, from 9.4.1.\n"
    end
  end

  # The Pin-moved trailer, the last line, names the upstream and the release, for the
  # hold a revert of the move calls for (tasks/pin_hold.rb).
  def test_the_commit_message_names_the_move_and_ends_with_its_trailer
    checkout do |root|
      message = curl_mover(root, Answers.new({})).message(finding("cacert", "2026-03-19", "2026-11-05"))

      assert_equal "chore: move Mozilla's CA certificates to 2026-11-05", message.lines.first.chomp
      assert_includes message.tr("\n", " "), "Mozilla's CA certificates behind upstream, at 2026-03-19,"
      # The build cop reverts a move, and a person may revert one too.
      assert_includes message.tr("\n", " "), "a revert of the move holds the pin back from 2026-11-05."
      assert(message.lines.all? { |line| line.chomp.size <= 72 }, message)
      assert_match(/\n\nPin-moved: cacert 2026-11-05\n\z/, message)
    end
  end

  HELD = <<~YAML
    watched: {}

    reverted:
      libffi: {version: "3.8.0", run: "https://github.com/outfit-rb/build-tools/actions/runs/1"}
      zlib: {version: "1.3.3", run: "https://github.com/outfit-rb/build-tools/actions/runs/2"}
  YAML

  # A newer release than the one a reverted move took the pin to may
  # hold the fix, and its move clears the hold.
  def test_a_move_past_the_release_a_reverted_move_took_the_pin_to_clears_its_hold
    checkout("inputs/upstreams.yml" => HELD) do |root|
      move = mover(root, Answers.new({ LIBFFI => libffi_releases }), "libffi" => SMALL.fetch("libffi").merge("reverted" => { "version" => "3.8.0" }))
      changed = move.call(finding("libffi", "3.5.2", "3.8.1"))

      assert_includes changed.keys, "inputs/upstreams.yml"
      assert_equal %w[zlib], PinHold.listed(move.read("inputs/upstreams.yml")).keys
    end
  end

  def test_a_move_to_the_release_a_reverted_move_took_the_pin_to_is_refused
    checkout("inputs/upstreams.yml" => HELD) do |root|
      move = mover(root, Answers.new({ LIBFFI => libffi_releases }), "libffi" => SMALL.fetch("libffi").merge("reverted" => { "version" => "3.8.1" }))

      error = assert_raises(PinMove::Error) { move.call(finding("libffi", "3.5.2", "3.8.1")) }
      assert_match(/was reverted/, error.message)
    end
  end

  def test_the_move_gives_each_upstream_its_hold_from_the_reverted_list
    checkout("inputs/sources.yml" => File.read(File.join(ROOT, "inputs/sources.yml")), "inputs/upstreams.yml" => "#{File.read(File.join(ROOT, 'inputs/upstreams.yml')).sub(/^reverted:.*\z/m, '')}#{HELD[/^reverted:.*\z/m]}") do |root|
      move = PinMove.load(root, Answers.new({}))

      assert_match(/was reverted/, assert_raises(PinMove::Error) { move.call(finding("zlib", "1.3.2", "1.3.3")) }.message)
    end
  end

  # Whether the move never moves the upstream +entry+: one held for a
  # person.
  def held?(entry) = entry["hold"]

  # Each part of the move of each upstream the move may move, as its
  # name, its entry, the version its pin holds today, and that version as
  # the license map names it: the version the watch compares, and the
  # release name of an upstream with release, with that release's
  # licenses.
  def movable_parts
    watch = PinWatch.load(ROOT)
    PinWatch.watched(entries, watch.sources).reject { |_, entry| held?(entry) }.flat_map do |name, entry|
      upstream = watch.upstreams.find { |candidate| candidate.name == name }
      current = watch.current(upstream)
      parts = [[name, entry, current, upstream.released(current)]]
      if (release = entry["release"])
        named = upstream.with(field: release.fetch("field"), current: nil)
        name_of_release = watch.current(named)
        parts << [name, entry.except("licenses", "also").merge(release.slice("licenses")), name_of_release, name_of_release]
      end
      parts
    end
  end

  # What the move needs of this checkout holds for every upstream it may
  # move: each licenses entry names the pin's version, and each pattern
  # of each other file captures it.
  def test_every_movable_pin_is_named_where_the_move_will_look
    licenses = File.read(File.join(ROOT, "inputs/licenses.yml")).split(/(?=^  - id: )/)
    movable_parts.each do |_, entry, version, licensed|
      entry.fetch("licenses", []).each do |id|
        assert licenses.any? { |text| text.start_with?("  - id: #{id}\n") && text.include?(licensed) }, "inputs/licenses.yml's #{id} names no #{licensed}"
      end
      entry.fetch("also", {}).each do |path, patterns|
        text = File.read(File.join(ROOT, path))
        patterns.each { |pattern| assert_equal version, text[Regexp.new(pattern), :version], "#{path}: #{pattern}" }
      end
    end
  end

  # Each library an input compiles in, whose version the move reads from
  # the input's archives, has an entry of its own that describes exactly
  # the platforms whose archives the move reads it from, and that build
  # of Ruby alone, so moving it says nothing of another build's copy or
  # of a platform it did not read; and the move's pattern reads the
  # entry's version out of the evidence the license audit looks for in
  # the same file (a C string, between NULs).
  def test_every_compiled_library_has_an_entry_the_move_can_read_its_version_into
    components = YAML.safe_load_file(File.join(ROOT, "inputs/licenses.yml")).fetch("components")
    sources = YAML.safe_load_file(File.join(ROOT, "inputs/sources.yml"))
    compiled = entries.reject { |_, entry| held?(entry) }.flat_map do |_, entry|
      entry.fetch("compiled", {}).flat_map do |platform, libraries|
        builds = entry.fetch("pins").map { |pin| sources.dig(*pin.split("."), "platforms", platform, "build") || "upstream" }
        libraries.map { |id, library| [id, platform, builds, library] }
      end
    end
    compiled.group_by(&:first).each do |id, reads|
      component = components.find { |each| each.fetch("id") == id }
      assert_equal reads.map { |read| read[1] }.sort, component&.fetch("platforms")&.sort, "inputs/licenses.yml's #{id} describes the platforms the move reads it from"
      assert_equal reads.flat_map { |read| read[2] }.uniq, Array(component["ruby_build"]), "inputs/licenses.yml's #{id} describes the build the move reads it from alone"
      evidence = component.fetch("embedded").map { |embedded| embedded.fetch("evidence") }
      reads.each do |_, platform, _, library|
        found = evidence.map { |text| "\0#{text}\0".b[Regexp.new(library.fetch("version").b), "version"] }
        assert_equal [component.fetch("version").to_s], found.uniq, "#{id}'s version pattern for #{platform} reads its evidence"
      end
    end
  end

  # Where a line may name a pin's version beside the input's name: the
  # pins and the license map, which the move rewrites; the record of what
  # changed; and the SHA-256s of what Gradle fetched, which name the
  # versions it resolved, and which a move of the Android Gradle plugin or
  # of Gradle regenerates (tasks/gradle_dependencies.rb).
  RECORDS = %w[
    CHANGELOG.md
    inputs/sources.yml
    inputs/licenses.yml
    runtime/mobile/android/gradle/verification-metadata.xml
    runtime/mobile/android-app-verification-metadata.xml
    test/fixtures/pin_watch
    test/pin_watch_test.rb
    test/pin_move_test.rb
].freeze

  # A line that names the version a pin holds today goes false when the
  # move moves the pin, unless the move rewrites it too: so outside the
  # files above, only a file inputs/upstreams.yml gives the move (also,
  # fixtures), or says names the version as a fact about that version
  # (named), may.
  def test_a_movable_pin_is_named_only_where_the_move_rewrites_it
    named = movable_parts.flat_map { |name, entry, version| named_where_a_move_leaves_it(name, entry, version) }

    assert_empty named, "a movable pin's version is named where a move leaves it"
  end

  # That test reads the tree it runs in, and a move runs it on the tree
  # it moved, where the pin holds the new version. A file that names
  # that version for another purpose, by chance (rubies.md's table of
  # zlib's newest release, when zlib's pin moved to it), failed the move's
  # proof, with no person there to list it. So those files are listed,
  # and this holds the versions that failed: zlib's 1.4, and Ruby's
  # 4.1.0, which tests and examples were written with before the pin
  # reached it.
  def test_a_pin_may_move_to_a_version_the_checkout_names_for_itself
    entries = YAML.safe_load_file(File.join(ROOT, "inputs/upstreams.yml")).fetch("watched")
    assert_empty named_where_a_move_leaves_it("zlib", entries.fetch("zlib"), "1.4")
    assert_empty named_where_a_move_leaves_it("ruby", entries.fetch("ruby"), "4.1.0")
  end

  # A line names a version only where the whole of it stands, not where
  # more of a version follows or comes before it; and, for Ruby, not where
  # it is the name of a folder in a ruby's library, which keeps its name
  # when the pin moves within its line.
  def test_a_line_names_a_version_where_the_whole_of_it_stands
    ruby = entries.fetch("ruby")
    whole = ["Ruby 4.1.0 builds every ruby", "ruby-4.1.0.tar.gz", "image: ruby:4.1.0-trixie", "Ruby (4.1.0)"]
    more = ["Ruby 4.1.0-preview1", "Ruby 4.1.0.dev", "Ruby 4.1.0.1", "Ruby 14.1.0", "Ruby 3.4.1.0", "ruby-4.1.0-1", "Ruby v4.1.0"]
    folders = ["lib/ruby/4.1.0/set.rb", "Ruby's 4.1.0/arm64-darwin/zlib.bundle", "lib/ruby/gems/4.1.0+5", 'File.join(lib, "ruby", "4.1.0")']

    assert_equal whole, (whole + more + folders).select { |line| names_version?(line, "4.1.0", ruby) }
    assert names_version?("zlib's /1.4/ folder", "1.4", entries.fetch("zlib"))
  end

  # The lines outside the files a move rewrites that name +version+
  # beside one of the names of the pin +name+, described by +entry+.
  def named_where_a_move_leaves_it(name, entry, version)
    words = Array(entry["names"] || name).map(&:downcase)
    left = RECORDS + entry.fetch("also", {}).keys + entry.fetch("fixtures", []) + entry.fetch("named", [])
    found = IO.popen(["git", "-C", ROOT, "grep", "-n", "-I", "-w", "-F", "-e", version, "--", ".", *left.map { |path| ":!#{path}" }], &:read)
    found.lines.select { |line| words.any? { |word| line.downcase.include?(word) } && names_version?(line, version, entry) }.map { |line| "#{name} #{version}: #{line[0, 150]}" }
  end

  # Whether +line+ names +version+ of the pin +entry+ describes. git
  # grep's -w takes the dot and the hyphen for ends of a word, so it finds
  # 4.1.0 in 4.1.0-preview1, 4.1.0.dev, 4.1.0+5, and 2.4.1.0, each of
  # which is another version.
  def names_version?(line, version, entry)
    folders = entry["abi"]&.then { |pattern| Regexp.new(pattern.gsub("{version}", Regexp.escape(version))) }
    whole = /(?<![\w.])#{Regexp.escape(version)}(?!\w|\.\d|-\d|\+\w|[-.](?:preview|rc|dev|alpha|beta|pre))/
    (folders ? line.gsub(folders, " ") : line).match?(whole)
  end

  def test_the_fetch_hashes_a_download_without_keeping_it
    server = LoopbackServer.new("/file" => [200, {}, "bytes of a release"])

    assert_equal Digest::SHA256.hexdigest("bytes of a release"), PinWatch::Fetch.new(timeout: 5).sha256(server.url("/file"))
  ensure
    server&.stop
  end

  def test_msys2_s_set_holding_no_package_of_a_licensed_base_moves_nothing
    checkout("inputs/sources.yml" => MSYS2_SOURCES, "inputs/licenses.yml" => MSYS2_LICENSES) do |root|
      move = mover(root, msys2_answers, "msys2" => { "licensed" => { "zlib-msys2-dll" => "mingw-w64-bzip2" } })

      error = assert_raises(PinMove::Error) { move.call(finding("msys2", "2026-12-05", "2026-12-08")) }
      assert_equal "MSYS2's set holds no package of mingw-w64-bzip2, which zlib-msys2-dll describes", error.message
    end
  end

  def test_msys2_s_set_whose_licensed_package_keeps_its_build_leaves_its_license_entry
    checkout("inputs/sources.yml" => MSYS2_SOURCES, "inputs/licenses.yml" => MSYS2_LICENSES) do |root|
      move = mover(root, msys2_answers(x64_zlib: "1.4-2", arm_zlib: "1.4-2"), MSYS2_ZLIB)
      changed = move.call(finding("msys2", "2026-12-05", "2026-12-08"))

      assert_equal MSYS2_LICENSES, move.read("inputs/licenses.yml")
      assert_equal %w[inputs/sources.yml CHANGELOG.md], changed.keys
    end
  end

  # MSYS2's release number (the 3 of 1.4-3) is its own rebuild of the
  # same upstream version, which the entry's version and name leave out.
  def test_msys2_s_set_whose_licensed_package_is_rebuilt_moves_the_release_number_of_its_entry_alone
    checkout("inputs/sources.yml" => MSYS2_SOURCES, "inputs/licenses.yml" => MSYS2_LICENSES) do |root|
      move = mover(root, msys2_answers(x64_zlib: "1.4-3", arm_zlib: "1.4-3"), MSYS2_ZLIB)
      move.call(finding("msys2", "2026-12-05", "2026-12-08"))

      assert_equal MSYS2_LICENSES.gsub("1.4-2", "1.4-3"), move.read("inputs/licenses.yml")
    end
  end

  def test_an_image_whose_tag_still_names_the_digest_it_held_moves_its_version_alone
    checkout("inputs/sources.yml" => HUB_IMAGES) do |root|
      move = mover(root, Answers.new(hub_tag("debian", "trixie-slim", "77" * 32)), hub_entries)
      move.call(finding("debian-trixie-slim", "2026-11-17", "2026-12-01"))

      assert_equal HUB_IMAGES.sub("2026-11-17", "2026-12-01"), move.read("inputs/sources.yml")
    end
  end

  def test_an_image_in_a_namespace_on_docker_hub_is_asked_for_under_that_namespace
    sources = "images:\n  tool:\n    version: 1.0.0\n    image: someone/tool:1.0.0@sha256:#{'66' * 32}\n"
    checkout("inputs/sources.yml" => sources) do |root|
      url = "https://hub.docker.com/v2/namespaces/someone/repositories/tool/tags/1.0.1"
      entry = { "page" => "https://hub.docker.com/", "pattern" => "(?<version>.)", "ships" => false, "pins" => ["images.tool"] }
      move = mover(root, Answers.new(url => JSON.generate("digest" => "sha256:#{'88' * 32}")), "tool" => entry)
      move.call(finding("tool", "1.0.0", "1.0.1"))

      assert_equal sources.gsub("1.0.0", "1.0.1").sub("66" * 32, "88" * 32), move.read("inputs/sources.yml")
    end
  end

  def test_a_version_nested_in_a_pin_that_is_not_the_pins_own_stays
    sources = SOURCES.sub("    sha256: #{OLD_SHA256}\n  agp", "    sha256: #{OLD_SHA256}\n    bundled:\n      version: 1.2.3\n  agp")
    checkout("inputs/sources.yml" => sources) do |root|
      move = mover(root, Answers.new(LIBFFI => libffi_releases), "libffi" => SMALL.fetch("libffi").merge("keep" => ["bundled"]))
      move.call(finding("libffi", "3.5.2", "3.8.1"))

      assert_includes move.read("inputs/sources.yml"), "    bundled:\n      version: 1.2.3\n"
      assert_includes move.read("inputs/sources.yml"), "    version: 3.8.1\n"
    end
  end

  def test_a_pin_whose_version_does_not_name_the_one_moved_from_stops_the_move
    checkout do |root|
      error = assert_raises(PinMove::Error) { mover(root, Answers.new(LIBFFI => libffi_releases)).call(finding("libffi", "3.4.0", "3.8.1")) }

      assert_equal "inputs/sources.yml's mobile.libffi has no version that names 3.4.0", error.message
    end
  end

  def test_a_pin_the_checkout_does_not_hold_stops_the_move
    checkout do |root|
      move = mover(root, Answers.new({}), "ghost" => AGP.merge("pins" => ["mobile.ghost"]))
      error = assert_raises(PinMove::Error) { move.call(finding("ghost", "1.0", "1.1")) }

      assert_equal "inputs/sources.yml has no mobile.ghost", error.message
    end
  end

  def test_a_move_that_leaves_its_pin_at_another_version_than_the_one_it_moved_to_stops
    sources = SOURCES.sub("agp: 9.4.1", "agp: 9.4.1.1")
    checkout("inputs/sources.yml" => sources) do |root|
      error = assert_raises(PinMove::Error) { mover(root, Answers.new({}), "agp" => AGP).call(finding("agp", "9.4.1", "9.5.0")) }

      assert_equal "the move left mobile.agp at 9.5.0.1, not 9.5.0", error.message
      assert_equal sources, mover(root, Answers.new({}), "agp" => AGP).read("inputs/sources.yml")
    end
  end

  def test_a_move_that_leaves_the_pins_of_one_upstream_at_different_versions_stops
    sources = SOURCES.sub("version: 3.5.2\n    url: https://github.com/libffi/libffi/releases/download/v3.5.2/libffi-3.5.2.tar.gz\n    sha256: #{OLD_SHA256}\n  ca-",
      "version: 3.5.2.1\n    url: https://github.com/libffi/libffi/releases/download/v3.5.2/libffi-3.5.2.tar.gz\n    sha256: #{OLD_SHA256}\n  ca-")
    checkout("inputs/sources.yml" => sources) do |root|
      error = assert_raises(PinMove::Error) { mover(root, Answers.new(LIBFFI => libffi_releases)).call(finding("libffi", "3.5.2", "3.8.1")) }

      assert_match(/\Amobile\.libffi, musl-ruby\.libffi hold different versions: 3\.8\.1, 3\.8\.1\.1\z/, error.message)
    end
  end

  def test_a_file_that_names_the_version_in_no_way_its_pattern_matches_stops_the_move
    path = "tasks/android_project.rb"
    also = { "agp" => AGP.merge("also" => { path => ['AGP = "(?<version>[^"]+)"'] }) }
    checkout(path => "      NOT_THE_PLUGIN = 1\n") do |root|
      error = assert_raises(PinMove::Error) { mover(root, Answers.new({}), also).call(finding("agp", "9.4.1", "9.5.2")) }

      assert_equal "#{path} has nothing AGP = \"(?<version>[^\"]+)\" matches with 9.4.1", error.message
    end
  end

  def test_a_changelog_with_no_unreleased_section_stops_the_move
    checkout("CHANGELOG.md" => "# Changelog\n") do |root|
      error = assert_raises(PinMove::Error) { mover(root, Answers.new({}), "agp" => AGP).call(finding("agp", "9.4.1", "9.5.0")) }

      assert_equal "CHANGELOG.md has no [Unreleased] section", error.message
    end
  end

  # The command CI's pin watch runs, on a calling repository's checkout
  # and a small checkout of build-tools whose one upstream is AGP's, with
  # --message and --changelog when asked, and what it answered yielded.
  def run_main(message: false, changelog: false, hold: nil)
    Dir.mktmpdir do |tools|
      FileUtils.mkdir_p(File.join(tools, "inputs"))
      File.write(File.join(tools, "inputs/upstreams.yml"), YAML.dump("watched" => { "agp" => AGP.merge({ "hold" => hold }.compact) }, "unwatched" => {}))
      checkout do |root|
        report = File.join(root, "report.json")
        File.write(report, JSON.generate([{ "name" => "agp", "status" => "newer", "current" => "9.4.1", "newer" => "9.5.0" }]))
        options = [*(["--message", File.join(root, "message.txt")] if message), *(["--changelog", "CHANGELOG.md"] if changelog)]
        out = StringIO.new
        err = StringIO.new
        status = PinMove.main(["--caller", root, *options, report, "agp"], fetch: Answers.new({}), tools:, out:, err:)
        yield status, out.string, err.string, root
      end
    end
  end

  def test_the_command_moves_the_pin_writes_its_commit_message_and_says_what_changed
    run_main(message: true, changelog: true) do |status, out, err, root|
      assert_equal [0, "", "moved    agp 9.4.1 -> 9.5.0: inputs/sources.yml, CHANGELOG.md\n"], [status, err, out]
      assert_includes File.read(File.join(root, "inputs/sources.yml")), "  agp: 9.5.0\n"
      assert_includes File.read(File.join(root, "CHANGELOG.md")), "- Android Gradle plugin 9.5.0, from 9.4.1.\n"
      assert_includes File.read(File.join(root, "message.txt")), "chore: move Android Gradle plugin to 9.5.0\n"
    end
  end

  def test_the_command_given_no_message_or_changelog_writes_neither
    run_main do |status, out, err, root|
      assert_equal [0, "", "moved    agp 9.4.1 -> 9.5.0: inputs/sources.yml\n"], [status, err, out]
      assert_equal CHANGELOG, File.read(File.join(root, "CHANGELOG.md"))
    end
  end

  def test_the_command_says_why_a_pin_could_not_move_and_changes_nothing
    run_main(hold: "A person moves it.") do |status, out, err, root|
      assert_equal [1, ""], [status, out]
      assert_equal "failed   agp 9.4.1 -> 9.5.0: agp is held: A person moves it.\n", err
      assert_equal SOURCES, File.read(File.join(root, "inputs/sources.yml"))
    end
  end

  def test_the_command_says_when_the_report_finds_no_such_pin_behind
    Dir.mktmpdir do |folder|
      report = File.join(folder, "report.json")
      File.write(report, "[]")
      err = StringIO.new

      assert_equal 1, PinMove.main([report, "agp"], fetch: Answers.new({}), tools: folder, out: StringIO.new, err:)
      assert_equal "#{report} does not find agp behind\n", err.string
    end
  end
end
