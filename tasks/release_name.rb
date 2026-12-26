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
    "visionos" => "visionos",
    "android" => "android",
  }.freeze

  # The platforms whose rubies a release holds only when the repository
  # that releases them asks for them (rubies.yml's inputs), so that a move
  # of its pin of this repository gives it no ruby it didn't ask for.
  ASKED_FOR = %w[visionos].freeze

  # What follows a platform's word in the names of its opt-in ruby
  # (docs/contributors/licensing.md, "Two rubies"), which mise's
  # precompiled Rubies never take, since none asks for that word.
  OPT_IN = "_optin"

  # The word for +platform+ (a name, such as x86_64-linux, or anything
  # whose to_s is one), or for its opt-in ruby with +opt_in+.
  def self.platform(platform, opt_in: false)
    "#{PLATFORMS.fetch(platform.to_s)}#{OPT_IN if opt_in}"
  end

  # The folder that holds +platform+'s ruby, which is its archive's top
  # folder and its SBOM's name: ruby-PLATFORM. It names no version, so a
  # ruby built from the same files is the same archive in any release.
  def self.folder(platform, opt_in: false)
    "ruby-#{platform(platform, opt_in:)}"
  end

  # The file names of what a release publishes for +platform+'s ruby of
  # Ruby +version+, by kind: the ruby's archive, its SPDX SBOM, its
  # NOTICES, and the bundle of the sources its licenses ask for.
  def self.assets(version, platform, opt_in: false)
    base = "ruby-#{version}.#{platform(platform, opt_in:)}"
    {
      archive: "#{base}.tar.gz",
      sbom: "#{base}.spdx.json",
      notices: "#{base}.notices.txt",
      sources: "#{base}.sources.tar.gz",
    }
  end

  # Whether +name+ is the archive of +platform+'s ruby (#assets), or of
  # its opt-in ruby with +opt_in+, of any version of Ruby.
  def self.archive?(name, platform, opt_in: false)
    name.start_with?("ruby-") && name.end_with?(".#{platform(platform, opt_in:)}.tar.gz")
  end

  # The version of Ruby that every ruby is built from, in ruby-build's
  # words (4.0.0, 4.0.0-preview1, 4.0.0-dev for Ruby's master), as
  # +sources+, the pins of inputs/sources.yml, give it.
  def self.ruby_version(sources)
    sources.fetch("ruby").fetch("version")
  end
end
