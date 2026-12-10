# frozen_string_literal: true

# The names a release gives each ruby's files. A file is named for the
# version of Ruby it holds and for its platform in the words jdx/ruby's
# releases use, which mise's precompiled Rubies read
# (ruby-VERSION.PLATFORM.tar.gz, in jdx/mise's src/plugins/core/ruby.rs,
# precompiled_versions_from_releases, at 2f56be02) and rv's follow, so
# that mise installs one of Outfit's rubies by its name, and a tool that
# matches words in a name, as mise's github backend does, finds the
# right one. No release names a version of Outfit's: its tag does.
module ReleaseName
  # Each platform's word, by its name in RubyGems.
  PLATFORMS = {
    "arm64-darwin" => "macos",
    "x86_64-linux" => "x86_64_linux",
    "aarch64-linux" => "arm64_linux",
    "x86_64-linux-musl" => "x86_64_linux_musl",
    "aarch64-linux-musl" => "arm64_linux_musl",
    "x64-mingw-ucrt" => "x86_64_windows",
    "aarch64-mingw-ucrt" => "arm64_windows",
    "ios" => "ios",
    "android" => "android",
  }.freeze

  # What follows a platform's word in the names of its copyleft ruby
  # (ADR 108 in setdef/Fledge), which mise's precompiled Rubies never
  # take, since none asks for that word.
  COPYLEFT = "_copyleft"

  # The word for +platform+ (a name, such as x86_64-linux, or anything
  # whose to_s is one), or for its copyleft ruby with +copyleft+.
  def self.platform(platform, copyleft: false)
    "#{PLATFORMS.fetch(platform.to_s)}#{COPYLEFT if copyleft}"
  end

  # The folder that holds +platform+'s ruby, which is its archive's top
  # folder and its SBOM's name: ruby-PLATFORM. It names no version, so a
  # ruby built from the same files is the same archive in any release.
  def self.folder(platform, copyleft: false)
    "ruby-#{platform(platform, copyleft:)}"
  end

  # The file names of what a release publishes for +platform+'s ruby of
  # Ruby +version+, by kind: the ruby's archive, its SPDX SBOM, its
  # NOTICES, and the source bundle of its LGPL libraries.
  def self.assets(version, platform, copyleft: false)
    base = "ruby-#{version}.#{platform(platform, copyleft:)}"
    {
      runtime: "#{base}.tar.gz",
      sbom: "#{base}.spdx.json",
      notices: "#{base}.notices.txt",
      sources: "#{base}.lgpl-sources.tar.gz",
    }
  end

  # The version of Ruby that +platform+'s ruby is built from, in
  # ruby-build's words (4.1.0, 4.1.0-preview2, 4.1.0-dev for Ruby's
  # master), as +sources+, the pins of runtime/sources.yml, give it.
  def self.ruby_version(sources, platform)
    pin = %w[ios android].include?(platform.to_s) ? sources.dig("mobile", "ruby-#{platform}") : sources.dig("ruby-build", "ruby")
    pin.fetch("version")
  end
end
