# frozen_string_literal: true

require "rubygems/package"
require "zlib"
require_relative "download_cache"
require_relative "github_api"
require_relative "release_docs/exceptions"
require_relative "release_name"

# Keeps Markdown docs showing the newest releases of two repositories
# that publish rubies: +releases+, whose rubies are of Ruby's releases,
# and +master+, whose rubies are of a commit of Ruby's master, each a
# Repository. It says on +out+ what it asks GitHub before each request,
# and downloads each archive it reads through +cache+, a DownloadCache,
# which checks it against the SHA-256 GitHub records for the file.
#
# The docs name a ruby's files by the version of Ruby in them, and show
# what the ruby prints, so each release of a newer Ruby takes a page's
# download links and example output out of date. This finds each such
# place by its form (Rules), takes from each repository the newest
# release that holds every file the docs name of it, and writes that
# release's version, tag, and rubies' facts in their place. A version
# that ends in dev is the master repository's, since only Ruby's master
# has one; the version of Ruby in example output, its OpenSSL, and its
# ABI are the releases repository's.
#
# A repository whose newest release's tag every URL of the docs already
# holds stays as it is, and none of its rubies is downloaded, so a run
# between releases downloads nothing.
#
# It also writes a page of everything that the releases repository's
# rubies may fail, skip, or lack, and fills each region of the docs that
# lists the examples of ruby/spec among it (Exceptions).
#
#   ruby -r ./tasks/release_docs -e 'exit ReleaseDocs.main(ARGV)' -- --message FILE [--page PAGE] RELEASES MASTER FOLDER... < TOKEN
class ReleaseDocs
  # No recent release could stand for a repository, or a ruby lacked a
  # fact.
  class Error < StandardError; end

  # How many of a repository's newest releases are asked for, to find
  # the newest that holds every file the docs name. A release of Ruby's
  # master leaves out each platform whose ruby didn't build that day, and
  # a platform that fails for two weeks needs a person, whom the run's
  # failure tells.
  RECENT = 14

  # The platform whose ruby gives the facts every ruby of a release
  # shares: its description, its ABI, and its OpenSSL.
  SHARED = "x86_64-linux"

  # The repository whose file of exceptions the docs show.
  TOOLS = "outfit-rb/build-tools"

  # The word of every ruby in file names, default and opt-in.
  WORDS = ReleaseName::PLATFORMS.values.flat_map { |word| [word + ReleaseName::OPT_IN, word] }.sort_by { -it.size }.join("|")

  # The word in file names of the ruby built for +platform+, a
  # RUBY_PLATFORM such as arm64-darwin25, whose macOS version a newer
  # build may raise.
  def self.word(platform)
    ReleaseName.platform(platform.sub(/\d+\z/, ""))
  rescue KeyError
    raise Error, "the docs show a ruby of #{platform}, a platform no release names"
  end

  # A repository whose releases publish rubies, by its +name+, such as
  # outfit-rb/builds, and a GitHubAPI of it, +github+.
  Repository = Data.define(:name, :github)

  # What one ruby's archive holds of what the ruby prints: its
  # +description+, RUBY_DESCRIPTION without the parser and platform;
  # +platform+, its RUBY_PLATFORM, such as arm64-darwin25; +abi+, the
  # folder of its standard library, such as 4.1.0+8; and +openssl+,
  # OpenSSL's version text.
  Ruby = Data.define(:description, :platform, :abi, :openssl) do
    # The facts of the ruby in the archive at +path+. Raises Error for
    # an archive that lacks one.
    def self.read(path)
      found = {}
      Zlib::GzipReader.open(path) do |gzip|
        Gem::Package::TarReader.new(gzip).each { |entry| found.merge!(facts(entry)) }
      end
      missing = members - found.keys
      raise Error, "#{File.basename(path)} holds no #{missing.join(' or ')}" unless missing.empty?

      new(**found)
    end

    private_class_method def self.facts(entry)
      case entry.full_name
      when %r{\A[^/]+/RUBY_DESCRIPTION\z} then { description: entry.read.strip }
      when %r{\A[^/]+/lib/ruby/([^/]+)/([^/]+)/rbconfig\.rb\z} then { abi: Regexp.last_match(1), platform: Regexp.last_match(2) }
      when %r{\A[^/]+/include/openssl/opensslv\.h\z} then { openssl: entry.read[/OPENSSL_VERSION_TEXT\s+"([^"]+)"/, 1] }.compact
      else {}
      end
    end

    # The ruby's RUBY_VERSION: 4.0.0 for 4.0.0preview2.
    def version = description[/\Aruby (\d+\.\d+\.\d+)/, 1]
  end

  # A published release, by its +tag+, with its +assets+: each file's
  # name, with its URL and SHA-256.
  Release = Data.define(:tag, :assets) do
    # The release that GitHub's API describes as +json+.
    def self.from(json)
      assets = json.fetch("assets").to_h do |asset|
        [asset.fetch("name"), [asset.fetch("browser_download_url"), asset["digest"].to_s.delete_prefix("sha256:")]]
      end
      new(tag: json.fetch("tag_name"), assets:)
    end

    # The version of Ruby in the release's file names, or nil for a
    # release that holds no ruby.
    def version = assets.keys.filter_map { |name| name[/\Aruby-(.+)\.(?:#{WORDS})\.tar\.gz\z/o, 1] }.first

    # The name the release gives the file of the ruby +word+ with
    # +extension+, such as .tar.gz.
    def file(word, extension) = "ruby-#{version}.#{word}#{extension}"

    # Whether the release holds a ruby, and every file of +files+, each
    # as [word, extension].
    def holds?(files) = !version.nil? && files.all? { |word, extension| assets.key?(file(word, extension)) }

    # The URL and SHA-256 of the archive of the ruby +word+.
    def archive(word) = assets.fetch(file(word, ".tar.gz"))
  end

  # +tools+ is the Repository whose file of exceptions the docs show.
  def initialize(releases:, master:, tools:, cache:, out:)
    @repositories = { releases:, master: }
    @tools = tools
    @cache = cache
    @out = out
  end

  # Rewrites each file of +paths+ to show the newest releases, writes the
  # file +page+, if given, whole from the exceptions of the releases
  # repository's rubies, and returns a line for each repository whose release a file now shows and
  # didn't before, such as "outfit-rb/builds v0.3.0, Ruby
  # 4.1.0". Raises Error when no recent release of a repository holds
  # every file the docs name of it.
  def update(paths, page: nil)
    pages = (paths - [page]).to_h { |path| [path, File.read(path)] }
    needs = Needs.new(names)
    pages.each_value { |text| Rules.apply(Exceptions.outside(text), needs) }
    listing = !page.nil? || pages.each_value.any? { |text| !Exceptions.regions(text).empty? }
    found = found(needs, listing:)
    shown = found.filter_map { |kind, release| show(kind, release, needs) }.to_h
    exceptions = exceptions(found, listing:)
    changed = shown.keys
    changed |= [:releases] if rewrite(pages, Facts.new(shown, names), exceptions)
    changed |= [:releases] if page && exceptions.write(page)
    found.keys.intersection(changed).map { |kind| "#{@repositories.fetch(kind).name} #{found[kind].tag}, Ruby #{found[kind].version}" }
  end

  # The newest release of each repository that the docs show anything of,
  # by kind, and of the releases repository when they are +listing+ its
  # rubies' exceptions.
  private def found(needs, listing:)
    kinds = @repositories.keys.select { |kind| needs.asked?(kind) || (listing && kind == :releases) }
    kinds.to_h { |kind| [kind, newest(kind, (needs.files(kind) + needs.words(kind).map { |word| [word, ".tar.gz"] }).uniq)] }
  end

  # The Exceptions of the rubies of the release the docs show.
  private def exceptions(found, listing:)
    return Exceptions.new(nil) unless listing

    Exceptions.read(releases: @repositories.fetch(:releases), tools: @tools, tag: found.fetch(:releases).tag, out: @out)
  end

  # Writes each page of +pages+ that +facts+ and +exceptions+ change, and
  # returns whether a region of examples changed.
  private def rewrite(pages, facts, exceptions)
    pages.count do |path, text|
      rewritten = exceptions.fill(Rules.apply(text, facts), original: text)
      File.write(path, rewritten) unless rewritten == text
      Exceptions.regions(rewritten) != Exceptions.regions(text)
    end.positive?
  end

  private def names = @repositories.transform_values(&:name)

  # The pair of +kind+ and the pair of +release+, the one the docs are to
  # show, and the rubies they show of it, by word; nil when they show
  # nothing of the repository, or its newest release already.
  private def show(kind, release, needs)
    return unless needs.asked?(kind)

    tags = needs.tags(kind)
    return if !tags.empty? && tags.all?(release.tag)

    [kind, [release, needs.words(kind).to_h { |word| [word, ruby(release, word)] }]]
  end

  private def newest(kind, files)
    repository = @repositories.fetch(kind)
    @out.puts "Reading the newest releases of #{repository.name}"
    published = repository.github.get("releases", per_page: RECENT).reject { |json| json["draft"] || json["prerelease"] }
    found = published.map { |json| Release.from(json) }.find { |release| release.holds?(files) }
    found or raise Error, "none of the #{RECENT} newest releases of #{repository.name} holds a ruby and every file the docs name: #{files.map(&:join).sort.join(', ')}"
  end

  private def ruby(release, word)
    url, sha256 = release.archive(word)
    raise Error, "GitHub records no SHA-256 of #{url} to check it against" if sha256.empty?

    Ruby.read(@cache.fetch(url, sha256))
  end

  # The places in a page that show a release, each found by its form,
  # and what takes each one's place: Rules.apply(text, answers), where
  # +answers+ is Needs, which records what each place asks for, or
  # Facts, which answers it. A place whose answer is nil stays as it is.
  module Rules
    # A file a release publishes (ReleaseName.assets).
    FILE = /ruby-(?<version>\d+\.\d+\.\d+(?:-[0-9a-z]+)?)\.(?<word>#{WORDS})(?<extension>\.tar\.gz|\.notices\.txt|\.spdx\.json|\.sources\.tar\.gz)\b/

    # A URL of a file of a repository's release, by the release's tag.
    TAG = %r{(?<=github\.com/)(?<repository>[\w.-]+/[\w.-]+)/releases/download/(?<tag>[^/\s]+)/}

    # A RUBY_DESCRIPTION, as ruby -v prints it, with the parser and the
    # platform after it, or as a ruby's RUBY_DESCRIPTION file holds it,
    # without them.
    DESCRIPTION = /ruby (?<version>\d+\.\d+\.\d+[0-9a-z]*) \(\d{4}-\d{2}-\d{2}(?:T[\d:]+Z)? \w+ \h{10,}\)(?:(?<flags>(?: \+\w+)*) \[(?<platform>[\w.-]+)\])?/

    # A block of commands and what they print.
    CONSOLE = /^```console\n.*?^```$/m

    # RUBY_VERSION, as a command prints it in a console block.
    VERSION = /\bRuby \d+\.\d+\.\d+(?![-.+\w])/

    # OpenSSL's version text, as OpenSSL::OPENSSL_LIBRARY_VERSION gives it.
    OPENSSL = /OpenSSL \d+\.\d+\.\d+[a-z]? \d{1,2} [A-Z][a-z]{2} \d{4}/

    # The version of Ruby in a mise.toml's tools.
    MISE = /^ruby = "(?<version>\d+\.\d+\.\d+[^"]*)"$/

    # The folder of Ruby's standard library in a path: lib/ruby/ABI/,
    # include/ruby-ABI, and an Android extension's
    # liboutfittedrubyext.ABI.
    ABI = %r{(?<=lib/ruby/|include/ruby-|liboutfittedrubyext\.)\d+\.\d+\.\d+(?:\+\d+)?(?=[/.`])}

    # +text+ with what +answers+ gives in place of each place that shows
    # a release.
    def self.apply(text, answers)
      text = text.gsub(FILE) { answers.file(kind($~[:version]), $~[:word], $~[:extension]) || $& }
      text = text.gsub(TAG) { (tag = answers.tag($~[:repository], $~[:tag])) ? "#{$~[:repository]}/releases/download/#{tag}/" : $& }
      text = text.gsub(DESCRIPTION) { description($~, answers) || $& }
      text = text.gsub(CONSOLE) { |block| block.gsub(VERSION) { (ruby = answers.ruby(:releases)) ? "Ruby #{ruby.version}" : $& } }
      text = text.gsub(OPENSSL) { answers.ruby(:releases)&.openssl || $& }
      text = text.gsub(MISE) { (version = answers.version(kind($~[:version]))) ? %(ruby = "#{version}") : $& }
      text.gsub(ABI) { answers.ruby(:releases)&.abi || $& }
    end

    # The repository a version of Ruby is of: :master for Ruby's master,
    # whose version alone ends in dev, and :releases for any other.
    def self.kind(version) = version.end_with?("dev") ? :master : :releases

    private_class_method def self.description(match, answers)
      ruby = answers.ruby(kind(match[:version]), match[:platform])
      return unless ruby

      match[:platform] ? "#{ruby.description}#{match[:flags]} [#{ruby.platform}]" : ruby.description
    end
  end

  # Answers Rules with nil, and records what each place asks for: of
  # each repository, by its kind, the files the docs name, the rubies
  # whose facts they show, and the tags their URLs hold.
  class Needs
    def initialize(names)
      @names = names
      @asked = Set.new
      @files = Hash.new { |hash, kind| hash[kind] = Set.new }
      @words = Hash.new { |hash, kind| hash[kind] = Set.new }
      @tags = Hash.new { |hash, kind| hash[kind] = Set.new }
    end

    # Whether the docs show anything of +kind+'s repository.
    def asked?(kind) = @asked.include?(kind)

    # The files the docs name of +kind+'s repository, each as [word,
    # extension].
    def files(kind) = @files[kind].to_a

    # The words of the rubies whose facts the docs show of +kind+'s
    # repository.
    def words(kind) = @words[kind].to_a

    # The tags the docs' URLs hold of +kind+'s repository.
    def tags(kind) = @tags[kind].to_a

    def file(kind, word, extension)
      @asked << kind
      @files[kind] << [word, extension]
      nil
    end

    def tag(repository, current)
      kind = @names.key(repository) or return
      @asked << kind
      @tags[kind] << current
      nil
    end

    def version(kind)
      @asked << kind
      nil
    end

    def ruby(kind, platform = nil)
      @asked << kind
      @words[kind] << ReleaseName.platform(SHARED) << (platform ? ReleaseDocs.word(platform) : ReleaseName.platform(SHARED))
      nil
    end
  end

  # Answers Rules with what the docs are to show: +shown+ holds, by
  # kind, each repository's release that the docs are to show, with the
  # rubies read from it, by word. A repository +shown+ lacks gets nil.
  class Facts
    def initialize(shown, names)
      @shown = shown
      @names = names
    end

    def file(kind, word, extension) = release(kind)&.file(word, extension)

    def tag(repository, _current) = release(@names.key(repository))&.tag

    def version(kind) = release(kind)&.version

    def ruby(kind, platform = nil)
      rubies = @shown.dig(kind, 1) or return
      rubies.fetch(platform ? ReleaseDocs.word(platform) : ReleaseName.platform(SHARED))
    end

    private def release(kind) = @shown.dig(kind, 0)
  end

  # What the commit that rewrites the docs says, given the lines #update
  # returned.
  def self.message(lines)
    <<~MESSAGE
      docs: show the rubies of the newest releases

      The docs' download links, file names, example output, and lists of
      what the rubies fail, skip, or lack show these releases, the newest
      that hold every ruby the docs name:

      #{lines.map { |line| "- #{line}" }.join("\n")}
    MESSAGE
  end

  # Rewrites the Markdown files under each folder that +argv+ names
  # after --message FILE and the repositories of Ruby's releases and of
  # Ruby's master, and writes the page of exceptions at --page PAGE, which
  # may be in one of the folders, when it is given, asking GitHub with the token on +stdin+, or none when
  # it is empty, and writes the commit message to FILE when it changed
  # one. Says on +err+ what it does. Returns the exit status: 0 when the
  # docs show the newest releases, 1 when they can't, and 2 for a wrong
  # command line.
  def self.main(argv, stdin: $stdin, err: $stderr, cache: DownloadCache.new, api: nil)
    page = argv[3] if argv[2] == "--page"
    option, path, releases, master, *folders = page ? argv.values_at(0, 1) + argv.drop(4) : argv
    unless option == "--message" && master && !folders.empty?
      err.puts "usage: ReleaseDocs.main([--message FILE [--page PAGE] RELEASES MASTER FOLDER...]), with the token on standard input"
      return 2
    end

    token = stdin.read.strip
    api ||= -> (name) { GitHubAPI.new(repository: name, token: (token unless token.empty?)) }
    repositories = { releases:, master:, tools: TOOLS }.transform_values { |name| Repository.new(name:, github: api.call(name)) }
    shown = new(**repositories, cache:, out: err).update(folders.flat_map { |folder| Dir.glob("**/*.md", base: folder).sort.map { |path| File.join(folder, path) } }, page:)
    File.write(path, message(shown)) unless shown.empty?
    err.puts(shown.empty? ? "The docs show the newest releases already" : shown)
    0
  rescue Error, GitHubAPI::Error, Outfit::Error => e
    err.puts "ReleaseDocs: #{e.message}"
    1
  end
end
