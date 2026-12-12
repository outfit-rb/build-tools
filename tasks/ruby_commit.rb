# frozen_string_literal: true

require "digest"
require "fileutils"
require "open3"
require "yaml"
require_relative "../lib/outfit/download"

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
# .github/scripts/ruby-source.sh makes the source from a record, in two
# containers of its image: #prepare, with the network, checks out the
# commit and downloads each gem, and checks each against the record before
# anything reads it; then tool/make-snapshot, with no network, makes a
# tarball shaped as a release's from that checkout, so it reads nothing the
# record doesn't pin.
#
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
  USAGE = "usage: ruby -r ./tasks/ruby_commit -e 'exit RubyCommit.main(ARGV)' -- prepare RECORD FOLDER"

  # Runs the command +argv+ names, with Ruby's repository at +repository+
  # and the gems from +rubygems+, and returns its exit status: prepare
  # RECORD FOLDER checks out, in FOLDER/ruby, the commit the record at
  # RECORD names, with its gems (#prepare).
  def self.main(argv, repository: REPOSITORY, rubygems: RUBYGEMS)
    command, *arguments = argv
    unless command == "prepare" && arguments.size == 2
      warn USAGE
      return 2
    end
    record, folder = arguments
    puts load(File.read(record)).prepare(folder, repository:, rubygems:)
    0
  rescue Error, Outfit::Error, SystemCallError => e
    warn "ruby_commit.rb: #{e.message}"
    1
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
    git(folder, "init", "--quiet", checkout)
    git(checkout, "remote", "add", "origin", repository)
    warn "Fetching #{revision} of Ruby's master from #{repository}"
    git(checkout, "-c", "http.lowSpeedLimit=1000", "-c", "http.lowSpeedTime=60", "fetch", "--quiet", "--depth", "1", "origin", "+#{revision}:refs/remotes/origin/master")
    archived = Digest::SHA256.hexdigest(git(checkout, "archive", "--format=tar", revision))
    raise Error, "Ruby's master at #{revision} has files whose SHA-256 is #{archived}, not #{sha256}, which the record pins" unless archived == sha256

    git(checkout, "checkout", "--quiet", "-b", "master", "--track", "origin/master")
    gems.each do |name, digest|
      url = "#{rubygems}downloads/#{name}"
      warn "Downloading #{url}"
      Outfit::Download.save(url, to: File.join(checkout, "gems", name), sha256: digest)
    end
    checkout
  end

  # The output of git, run in +folder+ with +arguments+, in binary.
  private def git(folder, *arguments)
    output, error, status = Open3.capture3("git", *arguments, chdir: folder, binmode: true)
    raise Error, "git #{arguments.join(' ')} failed in #{folder}: #{error.strip}" unless status.success?

    output
  end
end
