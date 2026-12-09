# frozen_string_literal: true

require "tmpdir"
require_relative "test_helper"
require_relative "support/loopback_server"
require_relative "support/msys2_databases"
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
    # The phone runtimes' libraries.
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
        name: libffi, as Fledge compiles it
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

    def member_sha256(url, member)
      @downloaded << url
      @sums.fetch([url, member])
    end
  end

  def libffi_releases(digest: "sha256:#{LIBFFI_381_SHA256}")
    JSON.generate([{ "tag_name" => "v3.8.1", "assets" => [{ "browser_download_url" => LIBFFI_381, "digest" => digest }] }])
  end

  def entries
    YAML.safe_load_file(File.join(ROOT, "runtime/upstreams.yml")).fetch("watched")
  end

  def checkout(files = {})
    Dir.mktmpdir do |root|
      { "runtime/sources.yml" => SOURCES, "runtime/licenses.yml" => LICENSES, "CHANGELOG.md" => CHANGELOG }.merge(files).each do |path, text|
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
    PinMove.new(root, entries.merge(changes) { |_, entry, change| entry.merge(change) }, answers)
  end

  def test_a_move_rewrites_each_pin_its_licenses_and_the_changelog_from_githubs_digest
    checkout do |root|
      move = mover(root, Answers.new(LIBFFI => libffi_releases))
      changed = move.call(finding("libffi", "3.5.2", "3.8.1"))
      move.save
      sources = File.read(File.join(root, "runtime/sources.yml"))

      assert_equal %w[runtime/sources.yml runtime/licenses.yml CHANGELOG.md], changed.keys
      assert_equal 2, sources.scan("version: 3.8.1\n").size
      assert_equal 2, sources.scan("url: #{LIBFFI_381}\n").size
      assert_equal 2, sources.scan("sha256: #{LIBFFI_381_SHA256}\n").size
      assert_includes sources, "  # libffi, for fiddle.\n"
      assert_includes sources, "other:\n  version: 3.5.2\n"
      licenses = File.read(File.join(root, "runtime/licenses.yml"))

      assert_includes licenses, "as rv-ruby compiles it\n    version: 3.5.2\n    evidence: \"3.5.2\\0\""
      assert_includes licenses, "    version: 3.8.1\n    download: #{LIBFFI_381}\n    evidence: \"3.8.1\\0\""
      assert_includes File.read(File.join(root, "CHANGELOG.md")), "## [Unreleased]\n\n### Changed\n\n- libffi 3.8.1, from 3.5.2.\n\n### Fixed\n"
    end
  end

  def test_a_version_with_a_comment_after_it_moves_and_keeps_the_comment
    sources = SOURCES.sub("version: 3.5.2\n", "version: 3.5.2 # libffi's own tag\n")
    checkout("runtime/sources.yml" => sources) do |root|
      move = mover(root, Answers.new(LIBFFI => libffi_releases))
      move.call(finding("libffi", "3.5.2", "3.8.1"))

      assert_includes move.read("runtime/sources.yml"), "  libffi:\n    version: 3.8.1 # libffi's own tag\n"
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
    checkout("runtime/sources.yml" => sources, "runtime/licenses.yml" => "  - id: compiler-rt\n    version: \"20261020\"\n") do |root|
      move = mover(root, Answers.new("https://api.github.com/repos/mstorsjo/llvm-mingw/releases?per_page=100" => releases))
      move.call(finding("llvm-mingw", "20261020", "20261117"))

      assert_equal "llvm-mingw:\n  version: \"20261117\"\n  hosts:\n    x86_64-linux:\n      url: #{new}\n" \
        "      sha256: e7a15a49a2ea95e9f3d8a9d0cfabe5052a4b10fb4777cc54de5a8c27b64bb701\n", move.read("runtime/sources.yml")
    end
  end

  def test_a_release_with_no_digest_is_downloaded_and_hashed
    checkout do |root|
      answers = Answers.new({ LIBFFI => libffi_releases(digest: nil) }, LIBFFI_381 => "ab" * 32)
      move = mover(root, answers)
      move.call(finding("libffi", "3.5.2", "3.8.1"))

      assert_equal [LIBFFI_381], answers.downloaded.uniq
      assert_equal 2, move.read("runtime/sources.yml").scan("sha256: #{'ab' * 32}\n").size
    end
  end

  def test_a_release_without_the_pinned_asset_moves_nothing
    checkout do |root|
      releases = JSON.generate([{ "tag_name" => "v3.8.1", "assets" => [] }])
      move = mover(root, Answers.new(LIBFFI => releases))
      error = assert_raises(PinMove::Error) { move.call(finding("libffi", "3.5.2", "3.8.1")) }

      assert_equal "#{LIBFFI} lists no asset #{LIBFFI_381}", error.message
      assert_equal SOURCES, move.read("runtime/sources.yml")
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

  def test_a_pin_named_in_a_pattern_and_a_sha256_beside_its_file
    licenses = "components:\n  - id: ca-certificates\n    version: cacert-2026-03-19\n  - id: ca-certificates-windows\n    version: cacert-2026-03-19\n"
    checkout("runtime/licenses.yml" => licenses, CA_FIXTURE => "old\n") do |root|
      new_url = "https://curl.se/ca/cacert-2026-11-05.pem"
      sha256 = Digest::SHA256.hexdigest("new\n")
      move = mover(root, Answers.new(new_url => "new\n", "#{new_url}.sha256" => "#{sha256}  cacert-2026-11-05.pem\n"))
      move.call(finding("ca-certificates", "2026-03-19", "2026-11-05"))
      sources = move.read("runtime/sources.yml")

      assert_includes sources, "    version: cacert-2026-11-05\n    url: #{new_url}\n    sha256: #{sha256}\n"
      assert_includes move.read("runtime/licenses.yml"), "version: cacert-2026-11-05"
      assert_includes move.read("CHANGELOG.md"), "- Mozilla's CA certificates 2026-11-05, from 2026-03-19.\n"
    end
  end

  CA_FIXTURE = "test/fixtures/cacert-curl.pem"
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

  # The audit tests write a CA bundle where a runtime holds
  # libexec/cert.pem, and the audit holds each to the SHA-256 its entry
  # pins, so the bundle they write moves with the pin.
  def test_a_move_of_the_ca_certificates_leaves_every_sha256_that_names_the_file_the_new_files
    bundle = "-----BEGIN CERTIFICATE-----\nnew\n-----END CERTIFICATE-----\n".b
    sha256 = Digest::SHA256.hexdigest(bundle)
    new_url = "https://curl.se/ca/cacert-2026-11-05.pem"
    checkout("runtime/licenses.yml" => CA_LICENSES, CA_FIXTURE => "old bundle\n") do |root|
      answers = Answers.new(new_url => bundle, "#{new_url}.sha256" => "#{sha256}  cacert-2026-11-05.pem\n")
      move = mover(root, answers, "ca-certificates" => { "pins" => ["musl-ruby.ca-certificates"], "fixtures" => [CA_FIXTURE] })
      changed = move.call(finding("ca-certificates", "2026-03-19", "2026-11-05"))
      move.save
      pinned = YAML.safe_load_file(File.join(root, "runtime/sources.yml")).dig("musl-ruby", "ca-certificates", "sha256")
      entry = YAML.safe_load_file(File.join(root, "runtime/licenses.yml")).fetch("components").first

      assert_includes changed.keys, CA_FIXTURE
      assert_equal [sha256], [pinned, *entry.fetch("sha256").values, Digest::SHA256.file(File.join(root, CA_FIXTURE)).hexdigest].uniq
    end
  end

  def test_a_move_refuses_a_ca_bundle_whose_bytes_are_not_the_sha256_upstream_records_for_it
    new_url = "https://curl.se/ca/cacert-2026-11-05.pem"
    checkout("runtime/licenses.yml" => CA_LICENSES, CA_FIXTURE => "old bundle\n") do |root|
      answers = Answers.new(new_url => "other bytes\n", "#{new_url}.sha256" => "#{'cd' * 32}  cacert-2026-11-05.pem\n")
      move = mover(root, answers, "ca-certificates" => { "pins" => ["musl-ruby.ca-certificates"], "fixtures" => [CA_FIXTURE] })

      assert_raises(PinMove::Error) { move.call(finding("ca-certificates", "2026-03-19", "2026-11-05")) }
      assert_empty move.texts
    end
  end

  def test_the_ca_certificates_upstream_names_the_bundle_the_audit_tests_write_and_it_is_the_pins_file
    fixtures = entries.fetch("ca-certificates").fetch("fixtures")
    pinned = YAML.safe_load_file(File.join(ROOT, "runtime/sources.yml")).dig("musl-ruby", "ca-certificates", "sha256")

    assert_equal [CA_FIXTURE], fixtures
    assert_equal pinned, Digest::SHA256.file(File.join(ROOT, CA_FIXTURE)).hexdigest
  end

  def test_gradle_moves_its_wrappers_properties_and_keeps_the_wrapper
    properties = "distributionSha256Sum=21bd5da2de49b642904077f38c0efdc7778e92b3ed0889392dca61b97e389607\n" \
      "distributionUrl=https\\://services.gradle.org/distributions/gradle-9.8.2-bin.zip\n"
    path = "lib/fledge/templates/android/gradle/wrapper/gradle-wrapper.properties"
    page = "docs/reference/platforms.md"
    checkout(path => properties, page => "the project's Gradle wrapper, which downloads Gradle 9.8.2. For a gem's extension\n") do |root|
      new_url = "https://services.gradle.org/distributions/gradle-9.9.2-bin.zip"
      move = mover(root, Answers.new("#{new_url}.sha256" => "ef" * 32))
      move.call(finding("gradle", "9.8.2", "9.9.2"))

      assert_equal "distributionSha256Sum=#{'ef' * 32}\ndistributionUrl=https\\://services.gradle.org/distributions/gradle-9.9.2-bin.zip\n", move.read(path)
      assert_includes move.read("runtime/sources.yml"), "sha256: #{'ef' * 32}\n    wrapper_sha256: 3b8a25775a69158b5ad2b1d17a80a88dc7b40a352a73eb27d06c612a7ce68e98\n"
      assert_equal "the project's Gradle wrapper, which downloads Gradle 9.9.2. For a gem's extension\n", move.read(page)
    end
  end

  def test_a_plain_value_pin_and_a_file_whose_pattern_no_longer_matches
    path = "lib/fledge/mobile_project/android.rb"
    checkout(path => "      AGP = \"9.4.1\"\n") do |root|
      move = mover(root, Answers.new({}))
      move.call(finding("agp", "9.4.1", "9.5.2"))

      assert_includes move.read("runtime/sources.yml"), "  agp: 9.5.2\n"
      assert_equal "      AGP = \"9.5.2\"\n", move.read(path)
    end
    checkout(path => "      AGP = \"9.3.0\"\n") do |root|
      error = assert_raises(PinMove::Error) { mover(root, Answers.new({})).call(finding("agp", "9.4.1", "9.5.2")) }

      assert_match(/\A#{path} has nothing .* matches with 9\.4\.1\z/, error.message)
    end
  end

  def test_an_alpine_package_moves_to_the_version_its_branch_serves_and_alone
    sources = "#{SOURCES}alpine-packages:\n  gcc: 15.2.0-r5\n  glib: 2.88.4-r0\n  glib-dev: 2.88.4-r0\n"
    checkout("runtime/sources.yml" => sources, "runtime/upstreams.yml" => File.read(File.join(ROOT, "runtime/upstreams.yml"))) do |root|
      move = PinMove.load(root, Answers.new({}))
      changed = move.call(finding("alpine-packages.glib", "2.88.4-r0", "2.88.5-r0"))

      assert_equal ["runtime/sources.yml"], changed.keys, "no Alpine package ships, so CHANGELOG.md stays"
      assert_equal sources.sub("glib: 2.88.4-r0", "glib: 2.88.5-r0"), move.read("runtime/sources.yml")
      assert_equal "chore: move Alpine's glib to 2.88.5-r0", move.message(finding("alpine-packages.glib", "2.88.4-r0", "2.88.5-r0")).lines.first.chomp
    end
  end

  ALPINE_LICENSES = <<~YAML
    components:
      - id: gcc-runtime-musl
        version: 15.2.0
        evidence: "GCC: (Alpine 15.2.0) 15.2.0"

      - id: gcc-runtime-alpine
        version: 15.2.0
        evidence: "GCC: (Alpine 15.2.0) 15.2.0"

      - id: rust-std-musl
        version: 1.96.1
        download: https://github.com/rust-lang/rust/tree/1.96.1
        evidence: /rustc/31fca3adb283cc9dfd56b49cdee9a96eb9c96ffd/
  YAML

  def alpine_checkout(&)
    sources = "#{SOURCES}alpine-packages:\n  gcc: 15.2.0-r5\n  rust: 1.96.1-r0\n"
    checkout("runtime/sources.yml" => sources, "runtime/licenses.yml" => ALPINE_LICENSES,
      "runtime/upstreams.yml" => File.read(File.join(ROOT, "runtime/upstreams.yml")), &)
  end

  # GCC's libgcc is compiled into the musl runtimes and AppImage's
  # runtime, so its move rewrites what the license map says of both, by
  # GCC's own version, and is a change an app's developer reads of.
  def test_an_alpine_package_that_ships_moves_its_licenses_and_the_changelog
    alpine_checkout do |root|
      move = PinMove.load(root, Answers.new({}))
      changed = move.call(finding("alpine-packages.gcc", "15.2.0-r5", "15.3.0-r0"))

      assert_equal %w[CHANGELOG.md runtime/licenses.yml runtime/sources.yml], changed.keys.sort
      assert_equal ALPINE_LICENSES.gsub("15.2.0", "15.3.0"), move.read("runtime/licenses.yml")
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

      assert_equal ALPINE_LICENSES.gsub("1.96.1", "1.100.1").sub(old, new), move.read("runtime/licenses.yml")
    end
  end

  RUST_SOURCES = <<~YAML
    ruby-build:
      rust:
        version: 1.99.1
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
      - id: rust-std-fledge
        version: 1.99.1
        download: https://github.com/rust-lang/rust/tree/1.99.1
        evidence: /rustc/58cf8f9c35b355199727627d07ae34a4e2846d67/

      - id: rust-std-android
        version: 1.99.1
        download: https://github.com/rust-lang/rust/tree/1.99.1
        evidence: /rustc/58cf8f9c35b355199727627d07ae34a4e2846d67/library/core/src/panicking.rs
  YAML

  RUST_FILES = {
    "mise.toml" => "# (channel-rust-1.99.1.toml).\nrust = { version = \"1.99.1\", profile = \"minimal\", os = [\"linux\", \"macos\"] }\n",
    "mise.rust.toml" => "rust = [\n  { version = \"1.99.1\", profile = \"minimal\", os = [\"linux\", \"macos\"] },\n" \
      "  { version = \"1.99.1-x86_64-pc-windows-gnu\", profile = \"minimal\", os = [\"windows/x64\"] },\n]\n",
    ".github/workflows/ci.yml" => "env:\n  RUST_TOOLCHAIN: \"1.99.1\"\n",
  }.freeze

  # Rust compiles YJIT and ZJIT into the runtimes' Ruby with its standard
  # library, and mise.toml's Rust builds the Android runtime's, so the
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
      "#{dist}/rust-std-1.100.1-aarch64-apple-darwin.tar.xz.sha256" => "#{'a4' * 32}  rust-std-1.100.1-aarch64-apple-darwin.tar.xz\n"
    )
    checkout(RUST_FILES.merge("runtime/sources.yml" => RUST_SOURCES, "runtime/licenses.yml" => RUST_LICENSES)) do |root|
      move = PinMove.new(root, entries, answers)
      changed = move.call(finding("rust", "1.99.1", "1.100.1"))

      assert_equal RUST_SOURCES.gsub("1.99.1", "1.100.1").sub("a1" * 32, "a3" * 32).sub("a2" * 32, "a4" * 32), move.read("runtime/sources.yml")
      assert_equal RUST_LICENSES.gsub("1.99.1", "1.100.1").gsub("58cf8f9c35b355199727627d07ae34a4e2846d67", "20ddd01716a87c0fcf06ae4752d85a4abc15bcdf"),
        move.read("runtime/licenses.yml")
      RUST_FILES.each { |path, text| assert_equal text.gsub("1.99.1", "1.100.1"), move.read(path), path }
      assert_includes changed.fetch("CHANGELOG.md"), "- Rust 1.100.1, from 1.99.1.\n"
      assert_empty answers.downloaded, "each SHA-256 is the one Rust publishes beside its tarball"
    end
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

  def msys2_answers(arm_zlib: "1.5-1")
    zlib = -> (prefix, version) { { name: "mingw-w64-#{prefix}-zlib", base: "mingw-w64-zlib", version:, sha256: "c#{version[0]}" * 32 } }
    bodies = {
      "https://repo.msys2.org/mingw/ucrt64/ucrt64.db" => Msys2Databases.tar(zlib.call("ucrt-x86_64", "1.5-1")),
      "https://repo.msys2.org/mingw/clangarm64/clangarm64.db" => Msys2Databases.tar(zlib.call("clang-aarch64", arm_zlib)),
      "https://repo.msys2.org/msys/x86_64/msys.db" => Msys2Databases.tar({ name: "make", version: "4.4.1-3", arch: "x86_64" }),
    }
    sums = { "ucrt64/mingw-w64-ucrt-x86_64" => "d1", "clangarm64/mingw-w64-clang-aarch64" => "d2" }.to_h do |path, sum|
      ["https://repo.msys2.org/mingw/#{path}-zlib-1.5-1-any.pkg.tar.zst.sig", sum * 32]
    end
    Answers.new(bodies, sums)
  end

  # MSYS2's packages move as one set, to the builds its databases name,
  # each file by the SHA-256 its database records and its signature's,
  # downloaded and hashed; a package's license entry moves with it, by
  # its own version and its upstream's.
  def test_msys2_s_set_moves_as_one_with_the_license_entries_of_its_packages
    answers = msys2_answers
    checkout("runtime/sources.yml" => MSYS2_SOURCES, "runtime/licenses.yml" => MSYS2_LICENSES) do |root|
      move = mover(root, answers, MSYS2_ZLIB)
      changed = move.call(finding("msys2", "2026-12-05", "2026-12-08"))

      expected = MSYS2_SOURCES.sub("2026-12-05", "2026-12-08")
        .sub("ucrt64/mingw-w64-ucrt-x86_64-zlib-1.4-2-any.pkg.tar.zst: {sha256: #{'a2' * 32}, signature: #{'b2' * 32}}",
          "ucrt64/mingw-w64-ucrt-x86_64-zlib-1.5-1-any.pkg.tar.zst: {sha256: #{'c1' * 32}, signature: #{'d1' * 32}}")
        .sub("clangarm64/mingw-w64-clang-aarch64-zlib-1.4-2-any.pkg.tar.zst: {sha256: #{'a3' * 32}, signature: #{'b3' * 32}}",
          "clangarm64/mingw-w64-clang-aarch64-zlib-1.5-1-any.pkg.tar.zst: {sha256: #{'c1' * 32}, signature: #{'d2' * 32}}")
      assert_equal expected, move.read("runtime/sources.yml")
      assert_equal MSYS2_LICENSES.gsub("1.4-2", "1.5-1").gsub("1.4", "1.5"), move.read("runtime/licenses.yml")
      assert_includes changed.fetch("CHANGELOG.md"), "- MSYS2's packages 2026-12-08, from 2026-12-05.\n"
      assert_equal 2, answers.downloaded.size, "only the new packages' signatures are downloaded"
    end
  end

  # One license entry describes MSYS2's zlib on both platforms, so a set
  # whose two zlibs would differ moves nothing.
  def test_msys2_s_set_whose_platforms_would_differ_in_a_licensed_package_moves_nothing
    checkout("runtime/sources.yml" => MSYS2_SOURCES, "runtime/licenses.yml" => MSYS2_LICENSES) do |root|
      move = mover(root, msys2_answers(arm_zlib: "1.4-3"), MSYS2_ZLIB)

      error = assert_raises(PinMove::Error) { move.call(finding("msys2", "2026-12-05", "2026-12-08")) }
      assert_equal "MSYS2's mingw-w64-zlib would differ between platforms (1.5-1, 1.4-3), and zlib-msys2-dll describes it on all", error.message
      assert_equal MSYS2_SOURCES, move.read("runtime/sources.yml")
    end
  end

  DEBS_SOURCES = <<~YAML
    ubuntu-jammy-packages:
      version: "2026-12-05"
      archives:
        x86_64-linux: https://archive.ubuntu.com/ubuntu
        aarch64-linux: https://ports.ubuntu.com/ubuntu-ports
      kept: https://launchpad.net/ubuntu/+archive/primary/+files
      packages:
        x86_64-linux:
          pool/main/g/glibc/libc6_2.35-0ubuntu3.19_amd64.deb: #{'a1' * 32}
          pool/main/m/make-dfsg/make_4.3-4.1build1_amd64.deb: #{'a2' * 32}
        aarch64-linux:
          pool/main/g/glibc/libc6_2.35-0ubuntu3.19_arm64.deb: #{'a3' * 32}
          pool/main/m/make-dfsg/make_4.3-4.1build1_arm64.deb: #{'a4' * 32}
  YAML

  # Each archive's index of jammy-updates' main names a new build of
  # libc6, and jammy's the build of make the set holds.
  def debs_answers
    index = -> (name, version, path, sha256) { Zlib.gzip("Package: #{name}\nVersion: #{version}\nFilename: #{path}\nSHA256: #{sha256}\n") }
    answers = {}
    { "https://archive.ubuntu.com/ubuntu" => %w[amd64 c1], "https://ports.ubuntu.com/ubuntu-ports" => %w[arm64 c2] }.each do |archive, (arch, sum)|
      answers["#{archive}/dists/jammy-updates/main/binary-#{arch}/Packages.gz"] =
        index.call("libc6", "2.35-0ubuntu3.20", "pool/main/g/glibc/libc6_2.35-0ubuntu3.20_#{arch}.deb", sum * 32)
      answers["#{archive}/dists/jammy/main/binary-#{arch}/Packages.gz"] =
        index.call("make", "4.3-4.1build1", "pool/main/m/make-dfsg/make_4.3-4.1build1_#{arch}.deb", "ff" * 32)
    end
    answers
  end

  # What runtime/upstreams.yml says of the set in the small checkout.
  DEBS = { "pins" => ["ubuntu-jammy-packages"], "suites" => %w[jammy-updates jammy], "components" => ["main"], "ships" => false }.freeze

  # Ubuntu's packages move as one set, each to the file the first suite
  # that has it names, by the SHA-256 its index records; nothing of the
  # set ships, so the changelog is left as it is.
  def test_a_set_of_debian_packages_moves_as_one_to_the_files_the_indexes_name
    answers = Answers.new(debs_answers)
    checkout("runtime/sources.yml" => DEBS_SOURCES) do |root|
      move = mover(root, answers, "ubuntu-jammy-packages" => DEBS)
      changed = move.call(finding("ubuntu-jammy-packages", "2026-12-05", "2026-12-09"))

      expected = DEBS_SOURCES.sub("2026-12-05", "2026-12-09")
        .sub("libc6_2.35-0ubuntu3.19_amd64.deb: #{'a1' * 32}", "libc6_2.35-0ubuntu3.20_amd64.deb: #{'c1' * 32}")
        .sub("libc6_2.35-0ubuntu3.19_arm64.deb: #{'a3' * 32}", "libc6_2.35-0ubuntu3.20_arm64.deb: #{'c2' * 32}")
      assert_equal expected, move.read("runtime/sources.yml")
      assert_equal ["runtime/sources.yml"], changed.keys
      assert_empty answers.downloaded, "each SHA-256 is the one the index records"
    end
  end

  TRIXIE_SOURCES = <<~YAML
    debian-trixie-desktop-tools:
      version: "2026-12-05"
      archives:
        x86_64-linux: https://deb.debian.org/debian
      kept-pool: https://snapshot.debian.org/archive/debian/20261201T000000Z
      packages:
        x86_64-linux:
          pool/main/libx/libxml2/libxml2_2.12.7_amd64.deb: #{'a1' * 32}
    other:
      kept-pool: https://snapshot.debian.org/archive/debian/20261201T000000Z
  YAML

  # A build published after the day a set's snapshot fallback names is not
  # in that snapshot, so a move takes the fallback to the day it moved the
  # set to, as late as that day goes, and leaves another set's alone.
  def test_a_set_of_debian_packages_that_keeps_a_snapshot_moves_the_snapshots_day_with_it
    index = Zlib.gzip("Package: libxml2\nVersion: 2.12.8\nFilename: pool/main/libx/libxml2/libxml2_2.12.8_amd64.deb\nSHA256: #{'c1' * 32}\n")
    answers = Answers.new("https://deb.debian.org/debian/dists/trixie/main/binary-amd64/Packages.gz" => index)
    checkout("runtime/sources.yml" => TRIXIE_SOURCES) do |root|
      move = mover(root, answers, "debian-trixie-desktop-tools" => { "pins" => ["debian-trixie-desktop-tools"], "suites" => ["trixie"], "components" => ["main"], "ships" => false })
      move.call(finding("debian-trixie-desktop-tools", "2026-12-05", "2026-12-09"))

      expected = TRIXIE_SOURCES.sub("2026-12-05", "2026-12-09").sub("libxml2_2.12.7_amd64.deb: #{'a1' * 32}", "libxml2_2.12.8_amd64.deb: #{'c1' * 32}")
        .sub("20261201T000000Z", "20261209T235959Z")
      assert_equal expected, move.read("runtime/sources.yml")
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
    checkout("runtime/sources.yml" => IMAGES) do |root|
      answers = Answers.new(quay_tag("x86_64", "2026.12.01-1", "44" * 32).merge(quay_tag("aarch64", "2026.12.01-1", "55" * 32)))
      move = mover(root, answers, "manylinux" => { "hold" => nil })
      move.call(finding("manylinux", "2026.11.21-1", "2026.12.01-1"))

      assert_equal IMAGES.gsub("2026.11.21-1", "2026.12.01-1").sub("11" * 32, "44" * 32).sub("22" * 32, "55" * 32), move.read("runtime/sources.yml")
      assert_empty answers.downloaded
    end
  end

  def test_an_image_whose_new_tag_quay_does_not_list_moves_nothing
    checkout("runtime/sources.yml" => IMAGES) do |root|
      empty = "https://quay.io/api/v1/repository/pypa/manylinux_2_28_aarch64/tag/?specificTag=2026.12.01-1&onlyActiveTags=true"
      answers = Answers.new(quay_tag("x86_64", "2026.12.01-1", "44" * 32).merge(empty => JSON.generate("tags" => [], "page" => 1)))
      move = mover(root, answers, "manylinux" => { "hold" => nil })
      error = assert_raises(PinMove::Error) { move.call(finding("manylinux", "2026.11.21-1", "2026.12.01-1")) }

      assert_equal "#{empty} lists no tag 2026.12.01-1", error.message
      assert_equal IMAGES, move.read("runtime/sources.yml")
    end
  end

  def test_an_image_on_a_registry_the_move_cannot_ask_stops_it
    sources = IMAGES.sub("quay.io/pypa/manylinux_2_28_aarch64", "ghcr.io/pypa/manylinux_2_28_aarch64")
    checkout("runtime/sources.yml" => sources) do |root|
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
    checkout("runtime/sources.yml" => HUB_IMAGES) do |root|
      answers = Answers.new(hub_tag("alpine", "3.24.4", "88" * 32))
      move = mover(root, answers, hub_entries)
      changed = move.call(finding("alpine", "3.24.3", "3.24.4"))

      assert_equal HUB_IMAGES.gsub("3.24.3", "3.24.4").sub("66" * 32, "88" * 32), move.read("runtime/sources.yml")
      assert_equal ["runtime/sources.yml"], changed.keys
    end
  end

  def test_an_image_under_a_tag_that_moves_takes_the_digest_the_tag_names_now
    checkout("runtime/sources.yml" => HUB_IMAGES) do |root|
      move = mover(root, Answers.new(hub_tag("debian", "trixie-slim", "99" * 32)), hub_entries)
      move.call(finding("debian-trixie-slim", "2026-11-17", "2026-12-01"))

      assert_equal HUB_IMAGES.sub("2026-11-17", "2026-12-01").sub("77" * 32, "99" * 32), move.read("runtime/sources.yml")
    end
  end

  def test_a_key_beside_the_url_that_the_move_cannot_know_stops_it
    sources = SOURCES.sub("version: 3.5.2\n    url:", "version: 3.5.2\n    file_sha256: 00\n    url:")
    checkout("runtime/sources.yml" => sources) do |root|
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
    tool = "[tools.\"http:android-ndk\"]\nversion = \"r30\"\nplatforms.linux-x64 = { url = \"#{old}\", checksum = \"sha256:#{OLD_SHA256}\" }\n"
    files = {
"runtime/sources.yml" => sources,
"runtime/licenses.yml" => "components:\n  - id: compiler-rt-ndk\n    version: r30\n",
"mise.android.toml" => tool,
"ndk.rb" => "RECOMMENDED = \"30.0.16248370\"\n",
}
    checkout(files) do |root|
      entry = entries.fetch("ndk")
      move = mover(root, Answers.new({ entry.fetch("page") => NDK_LISTING }, new => "ab" * 32),
        "ndk" => {
"also" => { "ndk.rb" => ['RECOMMENDED = "(?<version>[^"]+)"'] },
"release" => entry.fetch("release").merge("also" => { "mise.android.toml" => ['version = "(?<version>[^"]+)"'] }),
})
      watched = PinWatch.new(sources: YAML.safe_load(sources), upstreams: [PinWatch::Upstream.from("ndk", entry)], unwatched: {})

      assert_equal "31.0.2", watched.run(Answers.new(entry.fetch("page") => NDK_LISTING)).first.newer, "a preview is not the NDK's next version"
      move.call(finding("ndk", "30.0.16248370", "31.0.2"))

      assert_equal "mobile:\n  ndk:\n    version: r31\n    revision: 31.0.2\n    hosts:\n      x86_64-linux:\n        url: #{new}\n        sha256: #{'ab' * 32}\n",
        move.read("runtime/sources.yml")
      assert_equal "[tools.\"http:android-ndk\"]\nversion = \"r31\"\nplatforms.linux-x64 = { url = \"#{new}\", checksum = \"sha256:#{'ab' * 32}\" }\n",
        move.read("mise.android.toml")
      assert_equal "RECOMMENDED = \"31.0.2\"\n", move.read("ndk.rb")
      assert_includes move.read("runtime/licenses.yml"), "version: r31\n"
      assert_includes move.read("CHANGELOG.md"), "- NDK r31, from r30.\n"
    end
  end

  LLVM = "https://api.github.com/repos/llvm/llvm-project/releases?per_page=100"
  LLVM_OLD = "https://github.com/llvm/llvm-project/releases/download/llvmorg-23.1.4/clang+llvm-23.1.4-x86_64-pc-windows-msvc.tar.zst"
  LLVM_NEW = "https://github.com/llvm/llvm-project/releases/download/llvmorg-23.1.5/clang+llvm-23.1.5-x86_64-pc-windows-msvc.tar.zst"
  LLVM_SCRIPT = "https://raw.githubusercontent.com/llvm/llvm-project/llvmorg-23.1.5/llvm/utils/release/build_llvm_release.bat"

  # llvm-readobj is one file of LLVM's archive: the move hashes that
  # file, and reads the zlib and Zstandard it links from LLVM's release
  # script at the new tag, whose lines end in CR LF. GitHub lists the
  # asset with its + escaped, as %2B.
  def test_llvm_readobj_moves_the_file_it_takes_from_the_archive_and_the_libraries_it_links
    sources = "llvm-readobj:\n  version: 23.1.4\n  url: #{LLVM_OLD}\n  sha256: #{OLD_SHA256}\n" \
      "  path: clang+llvm-23.1.4-x86_64-pc-windows-msvc/bin/llvm-readobj.exe\n  file_sha256: #{'0f' * 32}\n"
    licenses = <<~YAML
      components:
        - id: llvm-readobj
          version: 23.1.4
          download: https://github.com/llvm/llvm-project/releases/tag/llvmorg-23.1.4
          sha256:
            tools/llvm-readobj.exe: #{'0f' * 32}

        - id: zlib-llvm-readobj
          version: 1.3.2
          download: https://github.com/madler/zlib/releases/download/v1.3.2/zlib-1.3.2.tar.gz
          embedded:
            - evidence: "deflate 1.3.2 "

        - id: zstd-llvm-readobj
          version: 1.5.7
          download: https://github.com/facebook/zstd/releases/tag/v1.5.7
    YAML
    releases = JSON.generate([{ "tag_name" => "llvmorg-23.1.5", "assets" => [{ "browser_download_url" => LLVM_NEW.sub("clang+llvm", "clang%2Bllvm"), "digest" => "sha256:#{'ab' * 32}" }] }])
    answers = Answers.new({ LLVM => releases, LLVM_SCRIPT => "set zlib_version=1.3.3\r\nset zstd_version=1.5.7\r\n" },
      [LLVM_NEW, "clang+llvm-23.1.5-x86_64-pc-windows-msvc/bin/llvm-readobj.exe"] => "cd" * 32)
    checkout("runtime/sources.yml" => sources, "runtime/licenses.yml" => licenses) do |root|
      move = PinMove.new(root, entries, answers)
      move.call(finding("llvm-readobj", "23.1.4", "23.1.5"))

      assert_equal "llvm-readobj:\n  version: 23.1.5\n  url: #{LLVM_NEW}\n  sha256: #{'ab' * 32}\n" \
        "  path: clang+llvm-23.1.5-x86_64-pc-windows-msvc/bin/llvm-readobj.exe\n  file_sha256: #{'cd' * 32}\n", move.read("runtime/sources.yml")
      assert_equal licenses.gsub("23.1.4", "23.1.5").gsub("0f" * 32, "cd" * 32).gsub("1.3.2", "1.3.3"), move.read("runtime/licenses.yml")
      assert_equal [LLVM_NEW], answers.downloaded, "the archive is downloaded once, for its file; GitHub records its own SHA-256"
      assert_includes move.read("CHANGELOG.md"), "- llvm-readobj 23.1.5, from 23.1.4.\n"
    end
  end

  def test_a_held_upstream_is_refused_with_its_reason
    checkout do |root|
      move = mover(root, Answers.new({}))
      error = assert_raises(PinMove::Error) { move.call(finding("ruby", "4.1.0-preview1", "4.1.0-preview2")) }

      assert_match(/\Aruby is held: The step from Ruby 4.1's preview to 4.1.0 is the maintainer's/, error.message)
      assert_includes move.movable, "libffi"
      refute_includes move.movable, "ruby"
    end
  end

  def test_a_second_move_before_a_release_keeps_the_version_the_changelog_moved_from
    checkout("lib/fledge/mobile_project/android.rb" => "AGP = \"9.4.1\"\n") do |root|
      move = mover(root, Answers.new({}))
      move.call(finding("agp", "9.4.1", "9.5.0"))
      move.call(finding("agp", "9.5.0", "9.5.2"))

      assert_equal 1, move.read("CHANGELOG.md").scan("Android Gradle plugin").size
      assert_includes move.read("CHANGELOG.md"), "- Android Gradle plugin 9.5.2, from 9.4.1.\n"
    end
  end

  # The Pin-moved trailer names the upstream and the release, for the
  # hold a revert of the move calls for (tasks/pin_hold.rb).
  def test_the_commit_message_names_the_move_and_ends_with_its_trailers
    checkout do |root|
      message = mover(root, Answers.new({})).message(finding("ca-certificates", "2026-03-19", "2026-11-05"))

      assert_equal "chore: move Mozilla's CA certificates to 2026-11-05", message.lines.first.chomp
      assert_includes message.tr("\n", " "), "Mozilla's CA certificates behind upstream, at 2026-03-19,"
      assert(message.lines.all? { |line| line.chomp.size <= 72 }, message)
      assert_match(/\n\nPin-moved: ca-certificates 2026-11-05\nProvenance: requested\n\z/, message)
    end
  end

  HELD = <<~YAML
    watched: {}

    reverted:
      libffi: {version: "3.8.0", run: "https://github.com/setdef/Fledge/actions/runs/1"}
      zlib: {version: "1.3.3", run: "https://github.com/setdef/Fledge/actions/runs/2"}
  YAML

  # A newer release than the one a reverted move took the pin to may
  # hold the fix, and its move clears the hold.
  def test_a_move_past_the_release_a_reverted_move_took_the_pin_to_clears_its_hold
    checkout("runtime/upstreams.yml" => HELD) do |root|
      move = mover(root, Answers.new({ LIBFFI => libffi_releases }), "libffi" => SMALL.fetch("libffi").merge("reverted" => { "version" => "3.8.0" }))
      changed = move.call(finding("libffi", "3.5.2", "3.8.1"))

      assert_includes changed.keys, "runtime/upstreams.yml"
      assert_equal %w[zlib], PinHold.listed(move.read("runtime/upstreams.yml")).keys
    end
  end

  def test_a_move_to_the_release_a_reverted_move_took_the_pin_to_is_refused
    checkout("runtime/upstreams.yml" => HELD) do |root|
      move = mover(root, Answers.new({ LIBFFI => libffi_releases }), "libffi" => SMALL.fetch("libffi").merge("reverted" => { "version" => "3.8.1" }))

      error = assert_raises(PinMove::Error) { move.call(finding("libffi", "3.5.2", "3.8.1")) }
      assert_match(/was reverted/, error.message)
    end
  end

  def test_the_move_gives_each_upstream_its_hold_from_the_reverted_list
    checkout("runtime/sources.yml" => File.read(File.join(ROOT, "runtime/sources.yml")), "runtime/upstreams.yml" => "#{File.read(File.join(ROOT, 'runtime/upstreams.yml')).sub(/^reverted:.*\z/m, '')}#{HELD[/^reverted:.*\z/m]}") do |root|
      move = PinMove.load(root, Answers.new({}))

      assert_match(/was reverted/, assert_raises(PinMove::Error) { move.call(finding("zlib", "1.3.2", "1.3.3")) }.message)
    end
  end

  SNAPSHOT_SHA = "7b1d8b0094e8258360200ff6cdbd4ab3e181882fa4c5b02aba1bee2289a431f1"
  SNAPSHOT_INDEX = %([{"date":"2026-12-07","filename":{"gz":"snapshot-master.tar.gz"},"sha256":{"gz":"#{SNAPSHOT_SHA}"}}])
  OLD_SNAPSHOT = "https://github.com/setdef/Fledge/releases/download/inputs-ruby-master-20261130-9edafa91ca/snapshot-master.tar.gz"

  # Each download the move asks of DownloadCache, which hands back the
  # file +path+ for any URL.
  class Downloads
    attr_reader :asked

    def initialize(path)
      @path = path
      @asked = []
    end

    def fetch(url, sha256)
      @asked << [url, sha256]
      @path
    end
  end

  def snapshot_checkout
    pin = "    version: 4.1.0-dev\n    url: #{OLD_SNAPSHOT}\n    sha256: #{OLD_SHA256}\n"
    sources = "mobile:\n  ruby-ios:\n#{pin}  ruby-android:\n#{pin}musl-ruby:\n  ruby:\n#{pin}ruby-build:\n  ruby:\n#{pin}"
    licenses = "components:\n  - id: ruby\n    version: 4.1.0dev (master 9edafa91ca)\n    download: #{OLD_SNAPSHOT}\n" \
      "    embedded:\n      - files: [launcher]\n        evidence: \"9edafa91ca\"\n" \
      "  - id: ruby-win32-fledge\n    version: 4.1.0dev (master 9edafa91ca)\n    download: #{OLD_SNAPSHOT}\n"
    checkout("runtime/sources.yml" => sources, "runtime/licenses.yml" => licenses) do |root|
      tarball = File.join(root, "snapshot-master.tar.gz")
      File.open(tarball, "wb") do |file|
        Zlib::GzipWriter.wrap(file) do |gzip|
          Gem::Package::TarWriter.new(gzip) do |tar|
            body = %(#define RUBY_REVISION "21ee43fb1e"\n)
            tar.add_file_simple("snapshot-master/revision.h", 0o644, body.bytesize) { |io| io.write(body) }
          end
        end
      end
      downloads = Downloads.new(tarball)
      entry = {
"ruby-master" => {
"pins" => %w[musl-ruby.ruby],
"field" => "url",
"current" => "inputs-ruby-master-(?<version>\\d{8})-",
"snapshot" => RubySnapshot::INDEX,
"names" => ["Ruby's master"],
"licenses" => ["ruby"],
},
}
      yield PinMove.new(root, entry, Answers.new({ RubySnapshot::INDEX => SNAPSHOT_INDEX }), repository: "setdef/Fledge", cache: downloads),
        downloads, tarball
    end
  end

  # Ruby serves only its newest snapshot, so the pins name a copy that a
  # pre-release of this repository keeps, which the move asks for, of
  # the very file it downloaded and checked against the index's SHA-256.
  def test_a_snapshot_moves_every_ruby_built_from_source_to_the_kept_copy_of_the_days_snapshot
    snapshot_checkout do |move, downloads, tarball|
      changed = move.call(finding("ruby-master", "20261130", "20261207"))
      kept = "https://github.com/setdef/Fledge/releases/download/inputs-ruby-master-20261207-21ee43fb1e/snapshot-master.tar.gz"

      assert_equal [["#{RubySnapshot::BASE}snapshot-master.tar.gz", SNAPSHOT_SHA]], downloads.asked
      assert_equal %w[runtime/sources.yml runtime/licenses.yml], changed.keys
      assert_equal 4, move.read("runtime/sources.yml").scan("url: #{kept}\n    sha256: #{SNAPSHOT_SHA}").size
      assert_equal 2, move.read("runtime/licenses.yml").scan("download: #{kept}\n").size
      assert_equal [["inputs-ruby-master-20261207-21ee43fb1e", tarball]], move.keeps.map { |keep| keep.values_at("tag", "file") }
      assert_includes move.keeps.first.fetch("notes"), SNAPSHOT_SHA
    end
  end

  def test_a_snapshot_the_index_no_longer_names_is_not_moved
    snapshot_checkout do |move, downloads, _tarball|
      assert_raises(PinMove::Error) { move.call(finding("ruby-master", "20261130", "20261206")) }
      assert_empty downloads.asked
      assert_empty move.keeps
    end
  end

  # Whether the move never moves the upstream +entry+: one held for a
  # person.
  def held?(entry) = entry["hold"]

  # Each part of the move of each upstream the move may move, as its
  # name, its entry, the version its pin holds today, and that version as
  # the license map names it: the version the watch compares, and the
  # release name of an upstream with release, with that release's
  # licenses and also.
  def movable_parts
    watch = PinWatch.load(ROOT)
    PinWatch.watched(entries, watch.sources).reject { |_, entry| held?(entry) }.flat_map do |name, entry|
      upstream = watch.upstreams.find { |candidate| candidate.name == name }
      current = watch.current(upstream)
      parts = [[name, entry, current, upstream.released(current)]]
      if (release = entry["release"])
        named = upstream.with(field: release.fetch("field"), current: nil)
        name_of_release = watch.current(named)
        parts << [name, entry.except("licenses", "also").merge(release.slice("licenses", "also")), name_of_release, name_of_release]
      end
      parts
    end
  end

  # What the move needs of this checkout holds for every upstream it may
  # move: each licenses entry names the pin's version, and each pattern
  # of each other file captures it.
  def test_every_movable_pin_is_named_where_the_move_will_look
    licenses = File.read(File.join(ROOT, "runtime/licenses.yml")).split(/(?=^  - id: )/)
    movable_parts.each do |_, entry, version, licensed|
      entry.fetch("licenses", []).each do |id|
        assert licenses.any? { |text| text.start_with?("  - id: #{id}\n") && text.include?(licensed) }, "runtime/licenses.yml's #{id} names no #{licensed}"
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
    components = YAML.safe_load_file(File.join(ROOT, "runtime/licenses.yml")).fetch("components")
    sources = YAML.safe_load_file(File.join(ROOT, "runtime/sources.yml"))
    compiled = entries.reject { |_, entry| held?(entry) }.flat_map do |_, entry|
      entry.fetch("compiled", {}).flat_map do |platform, libraries|
        builds = entry.fetch("pins").map { |pin| sources.dig(*pin.split("."), "platforms", platform, "build") || "upstream" }
        libraries.map { |id, library| [id, platform, builds, library] }
      end
    end
    compiled.group_by(&:first).each do |id, reads|
      component = components.find { |each| each.fetch("id") == id }
      assert_equal reads.map { |read| read[1] }.sort, component&.fetch("platforms")&.sort, "runtime/licenses.yml's #{id} describes the platforms the move reads it from"
      assert_equal reads.flat_map { |read| read[2] }.uniq, Array(component["ruby_build"]), "runtime/licenses.yml's #{id} describes the build the move reads it from alone"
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
    runtime/sources.yml
    runtime/licenses.yml
    docs/reference/licensing.md
    runtime/mobile/android/gradle/verification-metadata.xml
    runtime/mobile/android-app-verification-metadata.xml
    test/fixtures/pin_watch
    test/pin_watch_test.rb
    test/pin_move_test.rb
].freeze

  # A line that names the version a pin holds today goes false when the
  # move moves the pin, unless the move rewrites it too: so outside the
  # files above, only a file runtime/upstreams.yml gives the move (also),
  # or says names the version as a fact about that version (named), may.
  def test_a_movable_pin_is_named_only_where_the_move_rewrites_it
    named = movable_parts.flat_map { |name, entry, version| named_where_a_move_leaves_it(name, entry, version) }

    assert_empty named, "a movable pin's version is named where a move leaves it"
  end

  # That test reads the tree it runs in, and a move runs it on the tree
  # it moved, where the pin holds the new version. A file that names
  # that version for another purpose, by chance (mise.rust.toml's LLVM,
  # for bindgen's libclang, when llvm-readobj moved to that release, and
  # runtimes.md's table of zlib's newest release, when zlib's pin moved
  # to it), failed the move's proof, with no person there to list it. So
  # those files are listed, and this holds the two versions that failed.
  def test_a_pin_may_move_to_a_version_the_checkout_names_for_itself
    entries = YAML.safe_load_file(File.join(ROOT, "runtime/upstreams.yml")).fetch("watched")
    { "llvm-readobj" => "23.1.6", "zlib" => "1.4" }.each do |name, version|
      assert_empty named_where_a_move_leaves_it(name, entries.fetch(name), version), "#{name} #{version}"
    end
  end

  # The lines outside the files a move rewrites that name +version+
  # beside one of the names of the pin +name+, described by +entry+.
  def named_where_a_move_leaves_it(name, entry, version)
    words = Array(entry["names"] || name).map(&:downcase)
    left = RECORDS + entry.fetch("also", {}).keys + entry.fetch("named", [])
    found = IO.popen(["git", "-C", ROOT, "grep", "-n", "-I", "-w", "-F", "-e", version, "--", ".", *left.map { |path| ":!#{path}" }], &:read)
    found.lines.select { |line| words.any? { |word| line.downcase.include?(word) } }.map { |line| "#{name} #{version}: #{line[0, 150]}" }
  end

  def test_the_fetch_hashes_a_download_without_keeping_it
    server = LoopbackServer.new("/file" => [200, {}, "bytes of a release"])

    assert_equal Digest::SHA256.hexdigest("bytes of a release"), PinWatch::Fetch.new(timeout: 5).sha256(server.url("/file"))
  ensure
    server&.stop
  end
end
