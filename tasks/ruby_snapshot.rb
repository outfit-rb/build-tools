# frozen_string_literal: true

require "yaml"
require_relative "ruby_source"

# Ruby's source as tool/make-snapshot makes it, in the shape of a
# release's tarball, from a commit of Ruby's master that a calling
# repository records (RubyCommit): an earlier job of the caller's run makes
# it (source.yml), and every job pins its rubies to that tarball (.made),
# which it keeps in the download cache in place of a download.
#
# A release of Ruby comes a few times a year, and nothing built from one
# would meet a change in Ruby's master until the day the next Ruby is
# released. This moves the pins of the rubies Outfit builds from source to
# such a tarball (#pin), and the license audit's entries of Ruby with them
# (#licenses).
#
#   ruby tasks/ruby_snapshot.rb take FOLDER SHA256   # rewrites inputs/sources.yml and inputs/licenses.yml for the tarball in FOLDER, which it adds to the download cache
class RubySnapshot < Data.define(:date, :url, :sha256, :revision, :version)
  # The tarball is not what this expects.
  class Error < StandardError; end

  # The pins of inputs/sources.yml of Ruby's source, which every ruby is
  # built from, as paths.
  FROM_SOURCE = [%w[ruby]].freeze

  # The component of inputs/licenses.yml that describes Ruby's source,
  # whose revision a ruby's files hold evidence of.
  COMPONENT = "ruby"

  # Where Ruby's source is at a revision, which the license map gives as
  # each such component's download, so that a ruby's notices cite Ruby's
  # own repository, which keeps every revision, and not a snapshot that
  # Ruby serves for a day.
  SOURCE = "https://github.com/ruby/ruby/tree/"

  # The headers of a tarball that give Ruby's revision and version.
  HEADERS = %w[revision.h version.h include/ruby/version.h].freeze

  # The snapshot in the tarball +path+, which tool/make-snapshot made from
  # a revision of Ruby's source in an earlier job of the same run, and
  # whose SHA-256 that job computed as +sha256+. No index names it and no
  # URL serves it, so its day is the one its revision.h gives, and its
  # URL is Ruby's repository at its revision, as the license map's
  # download is. The build finds it in the download cache by that URL
  # and +sha256+ (DownloadCache#add).
  def self.made(path, sha256)
    raise Error, "#{sha256.inspect} is not a SHA-256" unless sha256.match?(/\A\h{64}\z/)

    headers = RubySource.read(path, HEADERS)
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
    { revision: define(headers, "revision.h", "RUBY_REVISION", /"(\h+)"/), version: version(headers) }
  end

  # Ruby's version in ruby-build's words, such as 4.1.0-dev for master,
  # whose patch level is -1, as +headers+, the text of version.h and
  # include/ruby/version.h by name, give it.
  def self.version(headers)
    major, minor = %w[MAJOR MINOR].map { |part| define(headers, "include/ruby/version.h", "RUBY_API_VERSION_#{part}", /(\d+)/) }
    teeny = define(headers, "version.h", "RUBY_VERSION_TEENY", /(\d+)/)
    dev = define(headers, "version.h", "RUBY_PATCHLEVEL", /(-?\d+)/) == "-1"
    "#{major}.#{minor}.#{teeny}#{'-dev' if dev}"
  end

  # The value the header +file+ of +headers+ defines +name+ as, the first
  # group of +value+.
  private_class_method def self.define(headers, file, name, value)
    text = headers.fetch(file) { raise Error, "the tarball has no #{file}" }
    text[/^#\s*define #{name} #{value.source}/, 1] or raise Error, "#{file} defines no #{name}"
  end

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
  # download (SOURCE at the revision) of COMPONENT this snapshot's, and
  # the evidence of Ruby's revision in it this snapshot's revision.
  def licenses(text)
    was = component(text, COMPONENT).fetch("embedded").first.fetch("evidence")
    move(text, COMPONENT, [[%(evidence: "#{was}"), %(evidence: "#{revision}")]])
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

  # Runs the command line +argv+ gives, `take FOLDER SHA256`, on the
  # checkout at +root+: moves its pins to the tarball in FOLDER, adds the
  # tarball to +cache+ (a DownloadCache), says on +out+ or +err+ what it
  # did, and returns the exit status, 0 or 1.
  def self.main(argv, root:, cache:, out: $stdout, err: $stderr)
    unless argv.size == 3 && argv.first == "take"
      err.puts "usage: ruby tasks/ruby_snapshot.rb take FOLDER SHA256"
      return 1
    end

    tarball = tarball(argv[1])
    snapshot = made(tarball, argv[2]).tap { |made| cache.add(tarball, made.url, made.sha256) }
    rewrite(File.join(root, "inputs", "sources.yml")) { |text| snapshot.pin(text) }
    rewrite(File.join(root, "inputs", "licenses.yml")) { |text| snapshot.licenses(text) }
    out.puts "Ruby's master of #{snapshot.date}, #{snapshot.version} at #{snapshot.revision}: #{snapshot.url}, SHA-256 #{snapshot.sha256}"
    0
  end

  private_class_method def self.rewrite(path)
    File.write(path, yield(File.read(path)))
  end
end

if $PROGRAM_NAME == __FILE__
  # Only the command needs these, which take longer to load than the rest
  # of the file runs.
  require_relative "download_cache"
  require_relative "../lib/outfit/download"
  exit RubySnapshot.main(ARGV, root: File.expand_path("..", __dir__), cache: DownloadCache.new)
end
