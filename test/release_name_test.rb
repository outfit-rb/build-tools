# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/release_name"
require_relative "../lib/outfit/platform"

class ReleaseNameTest < Minitest::Test
  # mise's precompiled Rubies take ruby-VERSION.PLATFORM.tar.gz, with
  # jdx/ruby's words for the platform (jdx/mise, src/plugins/core/ruby.rs,
  # precompiled_platform_for_target, at 2f56be02); rv takes the same form,
  # with _musl after a musl Linux's word.
  def test_a_ruby_is_named_for_its_ruby_and_its_platform_as_jdx_rubys_are
    assert_equal({
      archive: "ruby-4.0.0.x86_64_linux.tar.gz",
      sbom: "ruby-4.0.0.x86_64_linux.spdx.json",
      notices: "ruby-4.0.0.x86_64_linux.notices.txt",
      sources: "ruby-4.0.0.x86_64_linux.sources.tar.gz",
    }, ReleaseName.assets("4.0.0", "x86_64-linux"))
    assert_equal "ruby-4.0.0.macos.tar.gz", ReleaseName.assets("4.0.0", "arm64-darwin").fetch(:archive)
    assert_equal "ruby-4.0.0.arm64_linux.tar.gz", ReleaseName.assets("4.0.0", "aarch64-linux").fetch(:archive)
    assert_equal "ruby-4.1.0-dev.arm64_linux_musl.tar.gz", ReleaseName.assets("4.1.0-dev", "aarch64-linux-musl").fetch(:archive)
  end

  # mise's github backend takes only win, windows, win32, win64, or
  # mingw-w64 for Windows (jdx/mise, src/backend/asset_matcher.rs,
  # OS_PATTERNS, at 2f56be02), so mingw-ucrt alone would not do.
  def test_a_windows_ruby_is_named_with_the_word_windows
    assert_equal "x86_64_windows", ReleaseName.platform("x64-mingw-ucrt")
    assert_equal "arm64_windows", ReleaseName.platform(Outfit::Platform.find("aarch64-mingw-ucrt"))
  end

  def test_an_opt_in_ruby_is_named_apart_from_its_platforms_default
    assert_equal "ruby-4.0.0.x86_64_linux_optin.tar.gz", ReleaseName.assets("4.0.0", "x86_64-linux", opt_in: true).fetch(:archive)
    assert_equal "ruby-x86_64_linux_optin", ReleaseName.folder("x86_64-linux", opt_in: true)
  end

  def test_an_archive_is_known_by_its_platform_s_word_whatever_ruby_it_holds
    assert ReleaseName.archive?("ruby-4.1.0-dev.macos.tar.gz", "arm64-darwin")
    refute ReleaseName.archive?("ruby-4.1.0-dev.macos_optin.tar.gz", "arm64-darwin")
    assert ReleaseName.archive?("ruby-4.1.0-dev.macos_optin.tar.gz", "arm64-darwin", opt_in: true)
    refute ReleaseName.archive?("ruby-4.1.0-dev.macos.spdx.json", "arm64-darwin")
  end

  def test_every_platform_has_a_word
    assert_equal (Outfit::Platform.names + %w[ios visionos android]).sort, ReleaseName::PLATFORMS.keys.sort
  end

  def test_the_folder_names_no_version
    assert_equal "ruby-macos", ReleaseName.folder("arm64-darwin")
  end

  def test_every_rubys_version_is_the_version_of_rubys_source_pin
    assert_equal "4.1.0-dev", ReleaseName.ruby_version("ruby" => { "version" => "4.1.0-dev" })
  end

  def test_a_platform_with_no_word_is_refused
    assert_raises(KeyError) { ReleaseName.platform("sparc-solaris") }
  end
end
