# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "open3"
require "tmpdir"
require "yaml"
require_relative "../lib/outfit/download"
require_relative "ruby_snapshot"

# A commit of Ruby's master, as a record of it names it with everything
# Ruby's source is made from at that commit, each pinned, so that the
# source can be made again on any later day: GitHub keeps every commit of
# Ruby's master, RubyGems.org every release of a gem, and Docker Hub an
# image by its digest, where cache.ruby-lang.org serves a snapshot of
# master only until it makes the next.
#
# The record (#dump) names the commit by its whole hash (+revision+),
# the day its committer made it, in UTC (+date+), Ruby's version at it in
# ruby-build's words (+version+), the container image whose Ruby, git,
# and autoconf make the source (+image+, by digest), the SHA-256 of the
# tar that the image's git archive makes of the commit (+sha256+), and the
# SHA-256 of each bundled gem that Ruby's tool/make-snapshot puts in the
# source (+gems+, by file name). git fetches the commit by its SHA-1, so
# the record pins its files with a SHA-256 of their own; the image's git
# makes the same tar of a commit each time.
#
# .github/scripts/ruby-source.sh writes a record of the newest commit
# (.newest), in a container of the image it pins, and makes the source
# from a record, in two containers of the record's image: #prepare, with
# the network, checks out the commit and downloads each gem, and checks
# each against the record before anything reads it; then
# tool/make-snapshot, with no network, makes a tarball shaped as a
# release's from that checkout, so it reads nothing the record doesn't pin.
#
#   ruby -r ./tasks/ruby_commit -e 'exit RubyCommit.main(ARGV)' -- record IMAGE RECORD [CHANGELOG]
#   ruby -r ./tasks/ruby_commit -e 'exit RubyCommit.main(ARGV)' -- prepare RECORD FOLDER
class RubyCommit < Data.define(:revision, :date, :version, :image, :sha256, :gems)
  # A record, a checkout, or a command line that is not what this expects.
  class Error < StandardError; end

  # Ruby's repository, whose master the commit is of.
  REPOSITORY = "https://github.com/ruby/ruby.git"

  # Where each bundled gem is downloaded from, as tool/make-snapshot
  # downloads it (Ruby's tool/downloader.rb, Downloader::RubyGems).
  RUBYGEMS = "https://rubygems.org/"

  # The shape of each field of a record that a path or a command line
  # takes: a whole hash, an image by its digest, a SHA-256, and a gem's
  # file name, which can't leave the folder of gems.
  REVISION = /\A\h{40}\z/
  IMAGE = %r{\A[\w./:-]+@sha256:\h{64}\z}
  SHA256 = /\A\h{64}\z/
  GEM = /\A[\w.-]+\.gem\z/

  # How the command is run.
  USAGE = <<~TEXT
    usage: ruby -r ./tasks/ruby_commit -e 'exit RubyCommit.main(ARGV)' -- record IMAGE RECORD [CHANGELOG]
           ruby -r ./tasks/ruby_commit -e 'exit RubyCommit.main(ARGV)' -- prepare RECORD FOLDER
  TEXT

  # The settings with which git gives up on a fetch that stalls: under
  # 1,000 bytes a second for a minute.
  SLOW = %w[-c http.lowSpeedLimit=1000 -c http.lowSpeedTime=60].freeze

  # The kinds of change Keep a Changelog lists after Changed, in order.
  AFTER_CHANGED = %w[Deprecated Removed Fixed Security].freeze

  # Runs the command +argv+ names, with Ruby's repository at +repository+
  # and the gems from +rubygems+, and returns its exit status. record
  # IMAGE RECORD [CHANGELOG] writes to RECORD the record of the newest
  # commit of Ruby's master, made with IMAGE (.newest), and its entry to
  # the changelog CHANGELOG (#changelog). prepare RECORD FOLDER checks out,
  # in FOLDER/ruby, the commit the record at RECORD names, with its gems
  # (#prepare).
  def self.main(argv, repository: REPOSITORY, rubygems: RUBYGEMS)
    command, *arguments = argv
    case [command, arguments.size]
    in ["record", 2 | 3]
      image, record, changelog = arguments
      commit = Dir.mktmpdir { |folder| newest(folder, image:, repository:, rubygems:) }
      File.write(record, commit.dump)
      File.write(changelog, commit.changelog(File.read(changelog))) if changelog
      puts "Ruby's master of #{commit.date}, #{commit.version} at #{commit.revision}"
    in ["prepare", 2]
      puts load(File.read(arguments.first)).prepare(arguments.last, repository:, rubygems:)
    else
      warn USAGE
      return 2
    end
    0
  rescue Error, RubySnapshot::Error, Outfit::Error, SystemCallError, JSON::ParserError, KeyError => e
    warn "ruby_commit.rb: #{e.message}"
    1
  end

  # The newest commit of Ruby's master in +repository+, which it fetches
  # into +folder+/ruby, made with +image+, with the SHA-256 of each
  # bundled gem as RubyGems.org at +rubygems+ gives it. Run it in +image+,
  # whose git makes the tar its SHA-256 of the commit's files is of.
  def self.newest(folder, image:, repository: REPOSITORY, rubygems: RUBYGEMS)
    checkout = File.join(folder, "ruby")
    Git.run(folder, "init", "--quiet", checkout)
    warn "Fetching the newest commit of Ruby's master from #{repository}"
    Git.run(checkout, *SLOW, "fetch", "--quiet", "--depth", "1", repository, "+refs/heads/master:refs/remotes/origin/master")
    revision = Git.run(checkout, "rev-parse", "origin/master").strip
    headers = %w[version.h include/ruby/version.h].to_h { |name| [name, Git.run(checkout, "show", "#{revision}:#{name}")] }
    committed = Time.at(Integer(Git.run(checkout, "log", "-1", "--format=%ct", revision))).utc
    new(revision:, date: committed.strftime("%F"), version: RubySnapshot.version(headers), image:,
      sha256: Digest::SHA256.hexdigest(Git.run(checkout, "archive", "--format=tar", revision)),
      gems: gems(Git.run(checkout, "show", "#{revision}:gems/bundled_gems"), rubygems)).tap(&:check)
  end

  # The SHA-256 of each gem that +list+, the text of gems/bundled_gems,
  # names, by its file name, as RubyGems.org at +rubygems+ gives it for
  # the gem of the ruby platform: that is the gem its downloads/ serves
  # under that name, and RubyGems.org answers for another platform's, such
  # as rbs 4.2.0's for java, when the request names none.
  private_class_method def self.gems(list, rubygems)
    list.lines.grep_v(/\A\s*(?:#|$)/).to_h do |line|
      name, version = line.split
      url = "#{rubygems}api/v2/rubygems/#{name}/versions/#{version}.json?platform=ruby"
      warn "Reading the SHA-256 of #{name} #{version} from #{url}"
      ["#{name}-#{version}.gem", JSON.parse(Outfit::Download.read(url)).fetch("sha")]
    end
  end

  # The commit the record +text+, as #dump writes it, names. Raises
  # Error when it isn't YAML's mapping, or a field is missing or isn't of
  # its shape.
  def self.load(text)
    fields = YAML.safe_load(text)
    raise Error, "the record of Ruby's master is no mapping" unless fields.is_a?(Hash)

    missing = members.map(&:to_s) - fields.keys
    raise Error, "the record of Ruby's master gives no #{missing.join(', ')}" unless missing.empty?

    new(**fields.slice(*members.map(&:to_s)).transform_keys(&:to_sym)).tap(&:check)
  rescue Psych::Exception => e
    raise Error, "the record of Ruby's master is no record: #{e.message}"
  end

  # Raises Error unless each field a path or a command line takes is of
  # its shape.
  def check
    { "revision" => [revision, REVISION], "image" => [image, IMAGE], "sha256" => [sha256, SHA256] }.each do |name, (value, shape)|
      raise Error, "the record of Ruby's master gives #{value.inspect} as its #{name}" unless value.is_a?(String) && value.match?(shape)
    end
    raise Error, "the record of Ruby's master gives no gems by name and SHA-256" unless gems.is_a?(Hash) && !gems.empty?

    gems.each do |name, digest|
      raise Error, "the record of Ruby's master gives #{name.inspect}, SHA-256 #{digest.inspect}, as a gem" unless name.to_s.match?(GEM) && digest.to_s.match?(SHA256)
    end
  end

  # The record of this commit, as YAML.
  def dump = YAML.dump(to_h.transform_keys(&:to_s))

  # Checks the commit out of +repository+ in +folder+/ruby, on a branch
  # named master that tracks origin's master, as tool/make-snapshot
  # exports the branch it is on and stops on one with no upstream; checks
  # its files against +sha256+ before checking them out; and downloads
  # each of +gems+ from +rubygems+ into its gems/, checked against its
  # SHA-256, where tool/make-snapshot finds it and downloads nothing.
  # Returns the checkout's path. Raises Error, or Outfit::Error for a gem,
  # when anything can't be fetched or isn't what the record pins.
  def prepare(folder, repository: REPOSITORY, rubygems: RUBYGEMS)
    checkout = File.join(folder, "ruby")
    FileUtils.mkdir_p(folder)
    Git.run(folder, "init", "--quiet", checkout)
    Git.run(checkout, "remote", "add", "origin", repository)
    warn "Fetching #{revision} of Ruby's master from #{repository}"
    Git.run(checkout, *SLOW, "fetch", "--quiet", "--depth", "1", "origin", "+#{revision}:refs/remotes/origin/master")
    archived = Digest::SHA256.hexdigest(Git.run(checkout, "archive", "--format=tar", revision))
    raise Error, "Ruby's master at #{revision} has files whose SHA-256 is #{archived}, not #{sha256}, which the record pins" unless archived == sha256

    Git.run(checkout, "checkout", "--quiet", "-b", "master", "--track", "origin/master")
    gems.each do |name, digest|
      url = "#{rubygems}downloads/#{name}"
      warn "Downloading #{url}"
      Outfit::Download.save(url, to: File.join(checkout, "gems", name), sha256: digest)
    end
    checkout
  end

  # The text of CHANGELOG.md +text+ with this commit as the one entry of
  # Ruby's master under Unreleased, in its Changed: Unreleased says what
  # the next release holds, which is one commit of Ruby's master.
  def changelog(text)
    head = text.index("## [Unreleased]\n") or raise Error, "the changelog has no ## [Unreleased]"
    start = head + "## [Unreleased]\n".size
    stop = text.index(/^## \[/, start) || text.size
    section = text[start...stop].gsub(/^- Ruby's master of .*\n/, "")
    short = revision[0, 10]
    text[0...start] + changed(section, "- Ruby's master of #{date}, #{version} at [#{short}](#{RubySnapshot::SOURCE}#{short}).\n") + text[stop..]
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

  # The git the record and the checkout are made with.
  module Git
    # The output of git, run in +folder+ with +arguments+, in binary.
    # Raises Error, with what git said, when it fails.
    def self.run(folder, *arguments)
      output, error, status = Open3.capture3("git", *arguments, chdir: folder, binmode: true)
      raise Error, "git #{arguments.join(' ')} failed in #{folder}: #{error.strip}" unless status.success?

      output
    end
  end
end
