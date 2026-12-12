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
# This moves the pins of the rubies Outfit builds from source to that
# tarball (#pin), and the license audit's entries of Ruby with them
# (#licenses). The SHA-256 is the index's, so the build still checks the
# download. Ruby serves only the newest snapshot at that URL, so a pin of
# it builds only until the next day's replaces it: the day's build of
# Ruby's master runs the day Ruby publishes the snapshot, from a record
# of it (#dump) that names its day, revision, and SHA-256. For a
# revision no snapshot holds, a repository that calls rubies.yml makes
# the tarball with tool/make-snapshot in an earlier job of the same run,
# and every job pins its rubies to that tarball (.made), which it keeps
# in the download cache in place of a download.
#
#   ruby tasks/ruby_snapshot.rb fetch FILE [CHANGELOG]   # writes the record of the day's snapshot, and its entry
#   ruby tasks/ruby_snapshot.rb apply FILE   # rewrites inputs/sources.yml and inputs/licenses.yml
#   ruby tasks/ruby_snapshot.rb take FOLDER SHA256   # the same, for the tarball in FOLDER, which it adds to the download cache
class RubySnapshot < Data.define(:date, :url, :sha256, :revision, :version)
  # The index, the tarball, or a record is not what this expects.
  class Error < StandardError; end

  # Where the index and the tarballs are.
  BASE = "https://cache.ruby-lang.org/pub/ruby/snapshot/"

  # The index of master's snapshot.
  INDEX = "#{BASE}snapshot-master.json".freeze

  # The pins of inputs/sources.yml of Ruby's source, which every ruby is
  # built from, as paths.
  FROM_SOURCE = [%w[ruby]].freeze

  # The components of inputs/licenses.yml that describe Ruby's source:
  # Ruby, which a ruby's files hold evidence of its revision for, and
  # Ruby's win32/win32.c, which the Windows ruby compiles into its DLL
  # from the same source.
  COMPONENT = "ruby"
  SAME_SOURCE = %w[ruby-win32].freeze

  # Where Ruby's source is at a revision, which the license map gives as
  # each such component's download, so that a ruby's notices cite Ruby's
  # own repository, which keeps every revision, and not a snapshot that
  # Ruby serves for a day.
  SOURCE = "https://github.com/ruby/ruby/tree/"

  # The headers of a tarball that give Ruby's revision and version.
  HEADERS = %w[revision.h version.h include/ruby/version.h].freeze

  # The snapshot an index names: its day, and its gzip tarball's URL and
  # SHA-256.
  Index = Data.define(:date, :url, :sha256) do
    # The snapshot the index +json+ describes.
    def self.parse(json)
      entry = JSON.parse(json).first or raise Error, "the snapshot index lists no snapshot"
      name = entry.dig("filename", "gz") or raise Error, "the snapshot index names no gzip tarball"
      sha256 = entry.dig("sha256", "gz") or raise Error, "the snapshot index gives no SHA-256 for #{name}"
      new(date: entry.fetch("date"), url: "#{BASE}#{name}", sha256:)
    end
  end

  # The snapshot +index+ names, with Ruby's revision and version as the
  # headers at the top of its tarball, at +path+, give them: the short
  # revision of revision.h, and the version in ruby-build's words, such
  # as 4.1.0-dev for master, whose patch level is -1.
  def self.from(index, path)
    new(**index.to_h, **described(read_headers(path)))
  end

  # The snapshot in the tarball +path+, which tool/make-snapshot made from
  # a revision of Ruby's source in an earlier job of the same run, and
  # whose SHA-256 that job computed as +sha256+. No index names it and no
  # URL serves it, so its day is the one its revision.h gives, and its
  # URL is Ruby's repository at its revision, as the license map's
  # download is. The build finds it in the download cache by that URL
  # and +sha256+ (DownloadCache#add).
  def self.made(path, sha256)
    raise Error, "#{sha256.inspect} is not a SHA-256" unless sha256.match?(/\A\h{64}\z/)

    headers = read_headers(path)
    described = described(headers)
    day = %w[YEAR MONTH DAY].map { |part| define(headers, "revision.h", "RUBY_RELEASE_#{part}", /(\d+)/).to_i }
    new(date: format("%04d-%02d-%02d", *day), url: "#{SOURCE}#{described.fetch(:revision)}", sha256: sha256.downcase, **described)
  end

  # The one gzip tarball in +folder+, where a job downloads the artifact
  # that holds Ruby's source.
  def self.tarball(folder)
    found = Dir.glob("*.tar.gz", base: folder).sort
    raise Error, "#{folder} holds no gzip tarball of Ruby's source" if found.empty?
    raise Error, "#{folder} holds #{found.size} gzip tarballs, #{found.join(' and ')}, where one of Ruby's source goes" unless found.one?

    File.join(folder, found.first)
  end

  # The revision and version that +headers+, the text of each of HEADERS
  # by name, give.
  private_class_method def self.described(headers)
    revision = define(headers, "revision.h", "RUBY_REVISION", /"(\h+)"/)
    major, minor = %w[MAJOR MINOR].map { |part| define(headers, "include/ruby/version.h", "RUBY_API_VERSION_#{part}", /(\d+)/) }
    teeny = define(headers, "version.h", "RUBY_VERSION_TEENY", /(\d+)/)
    dev = define(headers, "version.h", "RUBY_PATCHLEVEL", /(-?\d+)/) == "-1"
    { revision:, version: "#{major}.#{minor}.#{teeny}#{'-dev' if dev}" }
  end

  # The text of each of HEADERS at the top of the tarball +path+, by name.
  private_class_method def self.read_headers(path)
    Zlib::GzipReader.open(path) do |gz|
      Gem::Package::TarReader.new(gz).each_with_object({}) do |entry, found|
        name = entry.full_name.sub(%r{\A[^/]+/}, "")
        found[name] = entry.read if HEADERS.include?(name)
      end
    end
  end

  # The value the header +file+ of +headers+ defines +name+ as, the first
  # group of +value+.
  private_class_method def self.define(headers, file, name, value)
    text = headers.fetch(file) { raise Error, "the tarball has no #{file}" }
    text[/^#\s*define #{name} #{value.source}/, 1] or raise Error, "#{file} defines no #{name}"
  end

  # The snapshot the record +text+, as #dump writes it, names.
  def self.load(text)
    fields = YAML.safe_load(text)
    missing = members.map(&:to_s) - fields.keys
    raise Error, "the record of Ruby's snapshot gives no #{missing.join(', ')}" unless missing.empty?

    new(**fields.slice(*members.map(&:to_s)).transform_keys(&:to_sym))
  end

  # The record of this snapshot, as YAML.
  def dump = YAML.dump(to_h.transform_keys(&:to_s))

  # The text of inputs/sources.yml +text+ with each from-source Ruby's
  # version, url, and sha256 this snapshot's, and every other line as
  # it was. Each pin gives the three on consecutive lines, in that order.
  def pin(text)
    pins = YAML.safe_load(text)
    blocks = FROM_SOURCE.map { |path| pins.dig(*path).values_at("version", "url", "sha256") }.uniq
    moved = blocks.reduce(text) do |result, (old_version, old_url, old_sha256)|
      result.gsub(/^(\s+)version: #{Regexp.escape(old_version.to_s)}\n\1url: #{Regexp.escape(old_url.to_s)}\n\1sha256: #{old_sha256}\n/) do
        indent = Regexp.last_match(1)
        "#{indent}version: #{version}\n#{indent}url: #{url}\n#{indent}sha256: #{sha256}\n"
      end
    end
    after = YAML.safe_load(moved)
    unmoved = FROM_SOURCE.reject { |path| after.dig(*path).values_at("version", "url", "sha256") == [version, url, sha256] }
    raise Error, "inputs/sources.yml gives no version, url, and sha256 in turn for #{unmoved.map { |path| path.join('.') }.join(', ')}" unless unmoved.empty?

    moved
  end

  # The text of inputs/licenses.yml +text+ with the version and the
  # download (SOURCE at the revision) of COMPONENT and of each
  # SAME_SOURCE component this snapshot's, and the evidence of Ruby's
  # revision in COMPONENT this snapshot's revision.
  def licenses(text)
    was = component(text, COMPONENT).fetch("embedded").first.fetch("evidence")
    moved = move(text, COMPONENT, [[%(evidence: "#{was}"), %(evidence: "#{revision}")]])
    SAME_SOURCE.reduce(moved) { |result, id| move(result, id, []) }
  end

  # The kinds of change Keep a Changelog lists after Changed, in order.
  AFTER_CHANGED = %w[Deprecated Removed Fixed Security].freeze

  # The text of CHANGELOG.md +text+ with this snapshot as the one entry of
  # Ruby's master under Unreleased, in its Changed: Unreleased says what
  # the next release holds, which is one day's snapshot.
  def changelog(text)
    head = text.index("## [Unreleased]\n") or raise Error, "the changelog has no ## [Unreleased]"
    start = head + "## [Unreleased]\n".size
    stop = text.index(/^## \[/, start) || text.size
    section = text[start...stop].gsub(/^- Ruby's master of .*\n/, "")
    text[0...start] + changed(section, "- Ruby's master of #{date}, #{version} at [#{revision}](#{SOURCE}#{revision}).\n") + text[stop..]
  end

  # The section +section+ of a changelog with +entry+ first under its
  # Changed, which goes where Keep a Changelog orders it when the
  # section has none.
  private def changed(section, entry)
    later = section.index(/^### (?:#{AFTER_CHANGED.join('|')})\n/)
    if section.include?("### Changed\n\n") then section.sub("### Changed\n\n", "### Changed\n\n#{entry}")
    elsif later then section.dup.insert(later, "### Changed\n\n#{entry}\n")
    elsif section.strip.empty? then "\n### Changed\n\n#{entry}#{section}"
    else section.sub(/\n*\z/, "\n\n### Changed\n\n#{entry}\n")
    end
  end

  private def component(text, id)
    YAML.safe_load(text).fetch("components").find { |entry| entry.fetch("id") == id } or
      raise Error, "inputs/licenses.yml has no #{id} component"
  end

  # +text+ with the component +id+'s version and download made this
  # snapshot's, and its +more+ edits, each within that component's lines.
  private def move(text, id, more)
    entry = component(text, id)
    lines = text[/^  - id: #{Regexp.escape(id)}\n.*?(?=^  - id: |\z)/m]
    edits = [
      ["version: #{entry.fetch('version')}", "version: #{version} (#{revision})"],
      ["download: #{entry.fetch('download')}", "download: #{SOURCE}#{revision}"],
      *more,
    ]
    text.sub(lines) { edits.reduce(lines) { |result, (old, new)| replace_once(result, old, new) } }
  end

  private def replace_once(text, old, new)
    raise Error, "inputs/licenses.yml has #{old} #{text.scan(old).size} times" unless text.scan(old).one?

    text.sub(old, new)
  end
end

if $PROGRAM_NAME == __FILE__
  command, *arguments = ARGV
  counts = { "fetch" => 1..2, "apply" => 1..1, "take" => 2..2 }
  abort "usage: ruby tasks/ruby_snapshot.rb fetch FILE [CHANGELOG] | apply FILE | take FOLDER SHA256" unless counts[command]&.cover?(arguments.size)
  root = File.expand_path("..", __dir__)
  # Only the commands that use the download cache need these, which take
  # longer to load than the rest of the file runs.
  unless command == "apply"
    require_relative "download_cache"
    require_relative "../lib/outfit/download"
  end
  snapshot = case command
  when "fetch"
    record, changelog = arguments
    index = RubySnapshot::Index.parse(Outfit::Download.read(RubySnapshot::INDEX))
    RubySnapshot.from(index, DownloadCache.new.fetch(index.url, index.sha256)).tap do |day|
      File.write(record, day.dump)
      File.write(changelog, day.changelog(File.read(changelog))) if changelog
    end
  when "apply" then RubySnapshot.load(File.read(arguments.first))
  else
    tarball = RubySnapshot.tarball(arguments.first)
    RubySnapshot.made(tarball, arguments.last).tap { |made| DownloadCache.new.add(tarball, made.url, made.sha256) }
  end
  unless command == "fetch"
    sources = File.join(root, "inputs", "sources.yml")
    licenses = File.join(root, "inputs", "licenses.yml")
    File.write(sources, snapshot.pin(File.read(sources)))
    File.write(licenses, snapshot.licenses(File.read(licenses)))
  end
  puts "Ruby's master of #{snapshot.date}, #{snapshot.version} at #{snapshot.revision}: #{snapshot.url}, SHA-256 #{snapshot.sha256}"
end
