# frozen_string_literal: true

require "json"
require "rubygems/package"
require "yaml"
require "zlib"

# A day's snapshot of Ruby's master, as cache.ruby-lang.org publishes it.
#
# A release of Ruby comes a few times a year, and nothing built from
# one would meet a change in Ruby's master until the day the next Ruby
# is released. Ruby's release tooling (tool/make-snapshot) publishes a
# tarball of master every day, in the shape of a release's, beside an
# index that gives its SHA-256.
#
# This moves the pins of the Rubies Outfit builds from source, every
# ruby's but Windows', to that tarball, and the license audit's
# entry for Ruby with them. The SHA-256 is the index's, so the build
# still checks the download.
#
# Ruby serves only the newest snapshot at that URL, so the pin watch
# keeps the tarball as a pre-release of a repository, named for
# its day and revision (RubySnapshot.tag), and pins that copy (+kept+),
# as tasks/pin_move.rb moves Ruby's master.
#
# To build against the day's snapshot in a scratch clone, before
# <tt>rake ruby</tt>:
#
#   ruby tasks/ruby_snapshot.rb   # rewrites inputs/sources.yml and inputs/licenses.yml
class RubySnapshot < Data.define(:date, :url, :sha256)
  # The index or the tarball is not what this expects.
  class Error < StandardError; end

  # Where the index and the tarballs are.
  BASE = "https://cache.ruby-lang.org/pub/ruby/snapshot/"

  # The index of master's snapshot.
  INDEX = "#{BASE}snapshot-master.json".freeze

  # The pins of inputs/sources.yml of the Rubies Outfit builds from a
  # tarball, as paths: each phone's, musl's, and the Ruby of glibc Linux,
  # macOS, and Windows (ruby-build).
  FROM_SOURCE = [%w[mobile ruby-ios], %w[mobile ruby-android], %w[musl-ruby ruby], %w[ruby-build ruby]].freeze

  # The component of inputs/licenses.yml that describes those Rubies.
  COMPONENT = "ruby"

  # The snapshot the index +json+ describes: its date, and its gzip
  # tarball's URL and SHA-256.
  def self.parse(json)
    entry = JSON.parse(json).first or raise Error, "the snapshot index lists no snapshot"
    name = entry.dig("filename", "gz") or raise Error, "the snapshot index names no gzip tarball"
    sha256 = entry.dig("sha256", "gz") or raise Error, "the snapshot index gives no SHA-256 for #{name}"
    new(date: entry.fetch("date"), url: "#{BASE}#{name}", sha256:)
  end

  # Ruby's short revision, as its revision.h at the top of the tarball
  # +path+ defines RUBY_REVISION.
  def self.revision(path)
    Zlib::GzipReader.open(path) do |gz|
      Gem::Package::TarReader.new(gz).each do |entry|
        next unless entry.full_name.match?(%r{\A[^/]+/revision\.h\z})

        return entry.read[/^#define RUBY_REVISION "(\h+)"/, 1] || raise(Error, "#{entry.full_name} defines no RUBY_REVISION")
      end
    end
    raise Error, "#{path} has no revision.h"
  end

  # The name of the pre-release that keeps the
  # snapshot of +date+ whose Ruby is at +revision+.
  def self.tag(date, revision)
    "inputs-ruby-master-#{date.delete('-')}-#{revision}"
  end

  # This snapshot as the pre-release of +repository+ (as "owner/name")
  # that keeps it, given Ruby's +revision+ in it: the same tarball, at a
  # URL that Ruby's next snapshot leaves alone.
  def kept(repository, revision)
    with(url: "https://github.com/#{repository}/releases/download/#{self.class.tag(date, revision)}/#{File.basename(url)}")
  end

  # The components of inputs/licenses.yml that name the same source by
  # its version and download alone: Ruby's win32/win32.c, compiled into
  # the DLL of the Windows Ruby that Outfit builds from it.
  SAME_SOURCE = %w[ruby-win32].freeze

  # Where Ruby's source is at a revision, which the license map gives as
  # each such component's download, so that a ruby's notices cite Ruby's
  # own repository, which keeps every revision, and not the copy of a
  # snapshot that a pin keeps only while it builds from it.
  SOURCE = "https://github.com/ruby/ruby/tree/"

  # The text of inputs/licenses.yml +text+ with the version, the download
  # (SOURCE at +revision+), and the evidence of Ruby's revision in the
  # from-source Rubies' COMPONENT
  # made this snapshot's, whose Ruby is at +revision+, and the version
  # and download of each SAME_SOURCE component too.
  def licenses(text, revision)
    was = component(text, COMPONENT).fetch("embedded").first.fetch("evidence")
    moved = move(text, COMPONENT, was, revision, [[%(evidence: "#{was}"), %(evidence: "#{revision}")]])
    SAME_SOURCE.reduce(moved) { |result, id| move(result, id, was, revision, []) }
  end

  # The text of inputs/sources.yml +text+ with each from-source Ruby's
  # url and sha256 this snapshot's, and every other line as it was.
  def pin(text)
    pins = YAML.safe_load(text)
    rubies = FROM_SOURCE.map { |path| pins.dig(*path) }
    lines = rubies.flat_map { |ruby| [["url: #{ruby.fetch('url')}", "url: #{url}"], ["sha256: #{ruby.fetch('sha256')}", "sha256: #{sha256}"]] }
    lines.uniq.reduce(text) { |result, (old, new)| replace(result, old, new) }
  end

  private def component(text, id)
    YAML.safe_load(text).fetch("components").find { |entry| entry.fetch("id") == id } or
      raise Error, "inputs/licenses.yml has no #{id} component"
  end

  # +text+ with the component +id+'s version and download made this
  # snapshot's, and its +more+ edits, each within that component's lines.
  private def move(text, id, was, revision, more)
    entry = component(text, id)
    lines = text[/^  - id: #{Regexp.escape(id)}\n.*?(?=^  - id: |\z)/m]
    edits = [
      ["version: #{entry.fetch('version')}", "version: #{entry.fetch('version').sub(was, revision)}"],
      ["download: #{entry.fetch('download')}", "download: #{SOURCE}#{revision}"],
      *more,
    ]
    text.sub(lines) { edits.reduce(lines) { |result, (old, new)| replace_once(result, old, new) } }
  end

  private def replace(text, old, new)
    raise Error, "inputs/sources.yml has no #{old}" unless text.include?(old)

    text.gsub(old, new)
  end

  private def replace_once(text, old, new)
    raise Error, "inputs/licenses.yml has #{old} #{text.scan(old).size} times" unless text.scan(old).one?

    text.sub(old, new)
  end
end

if $PROGRAM_NAME == __FILE__
  # Only the day's download needs these, which take longer to load than
  # the rest of the file runs.
  require_relative "download_cache"
  require_relative "../lib/outfit/download"
  root = File.expand_path("..", __dir__)
  sources = File.join(root, "inputs", "sources.yml")
  licenses = File.join(root, "inputs", "licenses.yml")
  snapshot = RubySnapshot.parse(Outfit::Download.read(RubySnapshot::INDEX))
  revision = RubySnapshot.revision(DownloadCache.new.fetch(snapshot.url, snapshot.sha256))
  File.write(sources, snapshot.pin(File.read(sources)))
  File.write(licenses, snapshot.licenses(File.read(licenses), revision))
  puts "Ruby's master of #{snapshot.date}, #{revision}: #{snapshot.url}, SHA-256 #{snapshot.sha256}"
end
