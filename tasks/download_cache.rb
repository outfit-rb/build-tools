# frozen_string_literal: true

require "digest"
require_relative "../lib/outfit/download"

# The folder the build tasks download their pinned inputs into, each
# checked against the SHA-256 inputs/sources.yml pins it to, and kept
# under that SHA-256, so no build downloads what one before it already
# has. By default it is the computer's, beside the rubies the builds
# keep (RubyBuilder::BuiltRuby), and builds running at once share it: each file is
# fetched once, while the others wait for it (Outfit::Download.save), and
# a file once there never changes.
class DownloadCache
  # How many times a URL is tried before the next one is.
  TRIES = 5

  # The seconds before the second try; each later wait doubles.
  FIRST_WAIT = 5

  # The longest wait, in seconds, between two tries.
  LONGEST_WAIT = 60

  # The cache folder every build on this computer shares:
  # <tt>$XDG_CACHE_HOME/outfit/downloads</tt>, or
  # <tt>~/.cache/outfit/downloads</tt>, read from +env+.
  def self.folder(env = ENV)
    base = env["XDG_CACHE_HOME"].to_s
    base = File.join(env["HOME"] || Dir.home, ".cache") if base.empty?
    File.join(File.expand_path(base), "outfit", "downloads")
  end

  # A cache in the folder +folder+ (default: DownloadCache.folder). A
  # URL that answers 408, 429, or a 5xx status, or whose connection
  # fails, is tried up to +tries+ times,
  # waiting +first_wait+ seconds, then twice that and so on up to
  # LONGEST_WAIT, by calling +sleeper+ (a hosted runner's download from
  # GitHub or Gradle fails now and then, and passes a minute later). Any
  # other failure, a 4xx or a SHA-256 mismatch, is final at once. These
  # tries replace Outfit::Download.save's own shorter ones, which a
  # developer at a terminal waits for, rather than multiply them. A
  # download slower than +pace+ (Outfit::Download::PACE) has stalled, and
  # is tried again as a broken connection is.
  def initialize(folder = DownloadCache.folder, tries: TRIES, first_wait: FIRST_WAIT, sleeper: Kernel.method(:sleep), pace: Outfit::Download::PACE)
    @folder = folder
    @tries = tries
    @first_wait = first_wait
    @sleeper = sleeper
    @pace = pace
  end

  # The path of +url+'s file in the cache, in a folder named for
  # +sha256+, downloaded and checked against +sha256+ unless a file with that SHA-256 is already there. When +url+
  # fails, each of +mirrors+ is tried in order, every one checked against
  # the same +sha256+, so a mirror can serve the pinned file and nothing
  # else; the file keeps +url+'s name whichever served it. Raises
  # Outfit::Error naming every URL and why it failed when none served it.
  def fetch(url, sha256, mirrors: [])
    path = path(url, sha256)
    return path if File.file?(path) && Digest::SHA256.file(path).hexdigest == sha256

    errors = [url, *mirrors].map do |source|
      puts "Downloading #{source}"
      return save_with_retries(source, path, sha256)
    rescue Outfit::Error => e
      e.message
    end
    raise Outfit::Error, errors.first if errors.one?

    raise Outfit::Error, "could not download #{File.basename(url)} from any of its #{errors.size} URLs:\n  #{errors.join("\n  ")}"
  end

  # Copies +file+ into the cache where #fetch keeps +url+'s download,
  # once its SHA-256 is +sha256+, and returns its path there: #fetch of
  # +url+ then finds it and downloads nothing. It is for a file no URL
  # serves, such as Ruby's source that an earlier job of the same run
  # made. Raises Outfit::Error, and copies nothing, when +file+'s
  # SHA-256 is another.
  def add(file, url, sha256)
    actual = Digest::SHA256.file(file).hexdigest
    raise Outfit::Error, "#{file} has the SHA-256 #{actual}, not #{sha256}" unless actual == sha256.downcase

    path = path(url, sha256)
    FileUtils.mkdir_p(File.dirname(path))
    FileUtils.cp(file, path)
    path
  end

  # Where the cache keeps +url+'s file: in a folder named for its
  # +sha256+, so that two files of one name never take each other's place.
  private def path(url, sha256)
    File.join(@folder, sha256.downcase, File.basename(url))
  end

  private def save_with_retries(source, path, sha256)
    tries = 1
    begin
      Outfit::Download.save(source, to: path, sha256:, waits: [], log: self, pace: @pace)
    rescue Outfit::Download::Unavailable, Outfit::Download::Unreachable => e
      raise if tries >= @tries

      wait = [@first_wait * (2 ** (tries - 1)), LONGEST_WAIT].min
      puts "#{e.message}; try #{tries + 1} of #{@tries} in #{wait} seconds"
      @sleeper.call(wait)
      tries += 1
      retry
    end
  end

  # Removes from the folder everything but the folders named for a
  # SHA-256 in +pinned+, so a set CI restored from an earlier run drops
  # the files of pins changed since, rather than growing with each. A
  # file removed that a build still wanted is only downloaded again.
  def prune(pinned)
    keep = pinned.to_set(&:downcase)
    Dir.children(@folder).each { |name| FileUtils.rm_rf(File.join(@folder, name)) unless keep.include?(name) } if Dir.exist?(@folder)
    nil
  end

  # The SHA-256 of the list of files the folder holds, each as
  # <tt>SHA256/NAME</tt>, sorted, without the lock files and partial
  # downloads Outfit::Download.save leaves; +nil+ when it holds none.
  # Each file's bytes are its SHA-256's, so the list is everything the
  # folder holds, and CI keys a saved set by it.
  def digest
    files = Dir.glob("*/*", base: @folder).reject { |name| name.end_with?(".lock", ".part") }.sort
    Digest::SHA256.hexdigest(files.map { |name| "#{name}\n" }.join) unless files.empty?
  end

  # Writes +lines+ to standard output and flushes it, so a build log
  # shows each download as it starts and moves. Through a pipe, Ruby
  # holds standard output back until its buffer fills, and a build killed
  # for taking too long would lose what it said last. Outfit::Download
  # reports a download's progress here.
  def puts(*lines)
    $stdout.puts(*lines)
    $stdout.flush
    nil
  end
end
