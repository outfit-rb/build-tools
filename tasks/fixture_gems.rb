# frozen_string_literal: true

require "digest"
require "fileutils"
require "rubygems/package"

# The gems written for Fledge's tests, in test/fixtures/gems, and the
# .gem files of them that fixtures keep (FOLDERS), in their vendor/cache,
# where fledge build and bundle install take them from, or in a folder a
# server on the loopback interface serves them from, so no test reaches a
# gem server of a third party. Each fixture's Gemfile.lock locks them from
# a host no name server answers for (gems.fledge.invalid), which a
# fixture served by that loopback server has Bundler's mirror setting
# send to it, and checks each file by its
# SHA-256, so a fixture keeps the files, not a recipe that could build
# other bytes elsewhere; test/fixture_gems_test.rb checks that each holds
# what its source does. rake test:fixture_gems builds them again after a
# source changes, and writes their SHA-256s into the lockfiles.
module FixtureGems
  ROOT = File.expand_path("..", __dir__)
  # The gems' sources, one folder each, named for the gem.
  SOURCES = File.join(ROOT, "test", "fixtures", "gems")
  # The platforms each gem is also built for besides its source build, as
  # a gem's precompiled builds are, and the Rubies those builds admit:
  # only Rubies older than any runtime's, so a runtime's Ruby takes the
  # source build and compiles it, as Ruby 4.1 takes sqlite3 2.10.2's.
  PLATFORMS = {
    "ledger" => %w[aarch64-linux-gnu aarch64-linux-musl arm64-darwin x64-mingw-ucrt x86_64-linux-gnu x86_64-linux-musl],
  }.freeze
  OLDER_RUBIES = "< 4.1.dev"
  # The time each file says it was built at, so that building one again
  # from the same source and RubyGems gives the same bytes.
  BUILT_AT = "1767225600"

  # The spec of every gem the sources build: each source build, and each
  # platform build.
  def self.specs
    Dir.children(SOURCES).sort.flat_map do |name|
      source = Gem::Specification.load(File.join(SOURCES, name, "#{name}.gemspec")) or raise "#{name}.gemspec loads no spec"
      [source, *PLATFORMS.fetch(name, []).map { |platform| precompiled(source, platform) }]
    end
  end

  # A platform build of +source+: its Ruby files alone, for +platform+ and
  # older Rubies, depending on nothing.
  def self.precompiled(source, platform)
    source.dup.tap do |spec|
      spec.platform = platform
      spec.required_ruby_version = OLDER_RUBIES
      spec.extensions = []
      spec.files = spec.files.grep(%r{\Alib/})
      spec.dependencies.clear
    end
  end

  # The spec of the gem whose file is named +file_name+, or nil.
  def self.spec(file_name) = specs.find { |spec| spec.file_name == file_name }

  # The path of each file the source of +spec+ puts in it.
  def self.sources(spec) = spec.files.to_h { |file| [file, File.join(SOURCES, spec.name, file)] }

  # Builds the gem of +spec+ into +path+.
  def self.build(spec, path)
    built = Dir.chdir(File.join(SOURCES, spec.name)) do
      with_build_time { Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) { File.expand_path(Gem::Package.build(spec, true)) } }
    end
    FileUtils.mv(built, path)
  end

  def self.with_build_time
    before = ENV.fetch("SOURCE_DATE_EPOCH", nil)
    ENV["SOURCE_DATE_EPOCH"] = BUILT_AT
    yield
  ensure
    ENV["SOURCE_DATE_EPOCH"] = before
  end

  # Where a fixture keeps the .gem files of its gems: vendor/cache, where
  # fledge build and bundle install look first, and mirror, which the
  # fixture's gem server (.github/scripts/gem-mirror.rb) serves from, so
  # that a build must ask it.
  FOLDERS = %w[vendor/cache mirror].freeze
  FIXTURES = File.join(ROOT, "test", "fixtures")

  # The path of each .gem file the fixtures in +fixtures+ (by default
  # every fixture) keep.
  def self.kept(fixtures = Dir.glob(File.join(FIXTURES, "*")))
    fixtures.flat_map { |fixture| FOLDERS.flat_map { |folder| Dir.glob(File.join(fixture, folder, "*.gem")) } }
  end

  # The Gemfile.lock that checks the kept file at +path+.
  def self.lockfile(path) = path.sub(%r{/(?:#{FOLDERS.join('|')})/[^/]+\z}, "/Gemfile.lock")

  # Builds again each fixture gem in the fixtures in +fixtures+ (by
  # default every fixture), and writes its SHA-256 into the fixture's
  # Gemfile.lock.
  def self.refresh(fixtures = Dir.glob(File.join(FIXTURES, "*")))
    kept(fixtures).each do |path|
      spec = spec(File.basename(path)) or next
      build(spec, path)
      relock(lockfile(path), spec, Digest::SHA256.file(path).hexdigest)
    end
  end

  # The name a lockfile gives the gem of +spec+, such as
  # <tt>ledger (1.0.0-arm64-darwin)</tt>.
  def self.lock_name(spec) = (spec.platform.to_s == "ruby") ? "#{spec.name} (#{spec.version})" : "#{spec.name} (#{spec.version}-#{spec.platform})"

  def self.relock(lockfile, spec, sha256)
    name = lock_name(spec)
    File.binwrite(lockfile, File.binread(lockfile).sub(/^  #{Regexp.escape(name)} sha256=\h+$/, "  #{name} sha256=#{sha256}"))
  end
end
