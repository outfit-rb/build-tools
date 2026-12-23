# frozen_string_literal: true

require "date"
require "digest"
require "json"
require "net/http"
require "open3"
require "rubygems"
require "rubygems/package"
require "stringio"
require "time"
require "tmpdir"
require "uri"
require "yaml"
require "zlib"
require_relative "lint_files"

# Finds the pins of inputs/sources.yml that upstream has released a
# newer version of.
#
# Every input a ruby is built from is pinned, so a security fix
# upstream, in OpenSSL or in Ruby itself, reaches no app until the pin
# moves. Nothing in the pins says when upstream has moved, and a person
# who has to remember to look will not, every day, for every input.
#
# This reads where each pin is released (inputs/upstreams.yml), asks
# each upstream once for what it has released, and says, for each, the
# newest release in the pin's line and the newest beyond it. It changes
# nothing: what it finds is for the scheduled workflow to act on.
#
#   watch = PinWatch.load(".")
#   report = watch.run(PinWatch::Fetch.new(token: ENV["GITHUB_TOKEN"]))
#   report.map(&:status)   # => [:current, :newer, ...]
class PinWatch < Data.define(:sources, :upstreams, :unwatched)
  # Something an upstream's answer or a pin does not hold as expected.
  class Error < StandardError; end

  # How many days a pin held for a person may stay behind before the
  # watch fails, to call that person: longer than the planned move a hold
  # waits for takes (Ruby 4.0.0 to RubyInstaller-4.0.0-1 took three
  # days), and short enough that a fix upstream does not wait a season
  # unseen.
  HELD_DAYS = 30

  # When a pin's line has ended, as the watch tells it from the days its
  # upstream released on, with no support policy read: newer lines have
  # released on ENDED_RELEASES days or more since the line's newest
  # release, and that release is older than ENDED_DAYS, or than
  # ENDED_GAPS times the longest the upstream's listing ever went between
  # two releases, whichever is longer. Measured against every line
  # OpenSSL's, RubyInstaller's, jdx/ruby's, and Ruby's histories hold, it
  # called no line ended that released again, and called OpenSSL's ended
  # lines ended 181 to 189 days after their last release.
  ENDED_DAYS = 180
  ENDED_GAPS = 1.5
  ENDED_RELEASES = 3

  # What the watch found for one upstream: the pin's version, the newest
  # release in its line, and the newest beyond the line, or the error
  # that kept it from knowing; for a pin held for a person, why, the day
  # the oldest release newer than the pin came out, when the upstream
  # dates its releases, and whether that was more than HELD_DAYS ago; for
  # a pin whose newest release is one a reverted move took it to, that
  # move's hold (inputs/upstreams.yml's reverted); and, for a pin whose
  # only newer release is beyond its line, the day its line last
  # released, when the upstream dates it, and whether the line has ended;
  # and, for each newer release the watch does not take, the reason.
  class Finding < Data.define(:name, :pins, :ships, :current, :newer, :beyond, :error, :held, :since, :overdue, :reverted, :last, :ended, :withheld)
    # :error when the upstream could not be read; when it has a release
    # in the pin's line newer than the pin, :overdue when the pin is held
    # and has been behind for longer than HELD_DAYS, :held when it is
    # held, :reverted when that release is the one a reverted move took
    # it to, and :newer otherwise; when its only newer release is in
    # another line, :ended when the pin's line has ended and :beyond
    # otherwise; and, when it has taken none and a newer release is
    # withheld, :withheld, and :current otherwise.
    def status
      if error then :error
      elsif newer && held then overdue ? :overdue : :held
      elsif newer && reverted then :reverted
      elsif newer then :newer
      elsif beyond then ended ? :ended : :beyond
      elsif withheld.any? then :withheld
      else :current
      end
    end

    # The line the command prints for the finding: its status, its
    # upstream's name, and what the watch found, in words.
    def summary
      [
        status.to_s.ljust(8),
        name.ljust(18),
        current,
        newer && "-> #{newer}",
        beyond && "(beyond its line: #{beyond})",
        last && "(its line last released on #{last})",
        ("its line has ended, and a person moves the pin to a newer one" if ended),
        error,
        newer && since && "(since #{since})",
        newer && held && "held for a person, who has #{HELD_DAYS} days: #{held}",
        reverted && "held back: its move to that release was reverted (#{reverted['run'] || reverted['revert']})",
        *withheld.map { |version, reason| "held back from #{version}: #{reason}" },
      ].compact.join(" ")
    end

    # The finding as JSON's types, for the report file.
    def to_h
      {
"name" => name,
"status" => status.to_s,
"pins" => pins,
"ships" => ships,
"current" => current,
"newer" => newer,
"beyond" => beyond,
"error" => error,
"held" => held,
"since" => since,
"reverted" => reverted,
"last" => last,
"withheld" => (withheld unless withheld.empty?),
}.compact
    end
  end

  # The days an upstream's listing dates its releases on, as they bear on
  # one pin's line: the day of the line's newest release, every day
  # anything came out, and the days a newer line released on.
  class Quiet < Data.define(:last, :days, :newer)
    # The days +dates+ gives each version, with +place+ saying of a
    # version whether its line is the pin's (0), older (-1), or newer (1);
    # nil when the upstream dates nothing. A line the listing holds no
    # release of last released before anything it lists.
    def self.from(dates, &place)
      dated = dates.transform_values { |day| Date.iso8601(day) }
      return nil if dated.empty?

      lines = dated.group_by { |version, _| place.call(version) }.transform_values { |pairs| pairs.map(&:last) }
      days = dated.values.uniq.sort
      new(last: lines.fetch(0, []).max || days.first, days:, newer: lines.fetch(1, []).uniq)
    end

    # How long the line may go with no release before it has ended: the
    # longer of ENDED_DAYS and ENDED_GAPS times the upstream's longest
    # silence between two releases.
    def limit
      [ENDED_DAYS, ENDED_GAPS * days.each_cons(2).map { |before, after| after - before }.max.to_i].max
    end

    # Whether the line has ended on +today+.
    def ended?(today)
      newer.count { |day| day > last } >= ENDED_RELEASES && today - last > limit
    end
  end

  # One Alpine package, read from its branch's index for each repository
  # and architecture (apk in inputs/upstreams.yml). A branch keeps only
  # each package's newest build, and CI installs NAME~UPSTREAM, the
  # version with its build number taken off, which any build of that
  # upstream version satisfies (.github/scripts/alpine-packages.sh). So a
  # pin is behind only when its indexes serve no build of its upstream
  # version, whichever version is higher: apk's versions need no order
  # of their own.
  class AlpinePackage < Data.define(:name, :indexes)
    # The upstream version of the apk version +version+: itself with its
    # build number (-rN) taken off.
    def self.upstream(version)
      version.sub(/-r\d+\z/, "")
    end

    # The URLs of the indexes +entry+ names, by architecture, from the
    # template +url+.
    def self.indexes(url, entry)
      entry.fetch("architectures").to_h do |arch|
        [arch, entry.fetch("repositories").map { |repository| url.gsub("{repository}", repository).gsub("{arch}", arch) }]
      end
    end

    # The build every architecture's index serves, when they do not each
    # serve a build of the upstream version of +current+, asking +answer+
    # for each index; nil when each does, whichever build it is.
    def newer(current, &answer)
      served = indexes.transform_values { |urls| urls.flat_map { |url| versions(answer.call(url), url) }.uniq }
      pinned = AlpinePackage.upstream(current)
      return nil if served.values.all? { |versions| versions.any? { |version| AlpinePackage.upstream(version) == pinned } }

      common = served.values.reduce(:&)
      return common.first if common.one?

      raise Error, unserved(served)
    end

    private def unserved(served)
      return "Alpine's indexes serve no #{name} on #{served.keys.join(' or on ')}" if served.values.all?(&:empty?)

      each = served.map { |arch, versions| "#{versions.empty? ? 'nothing' : versions.join(' and ')} on #{arch}" }
      "Alpine's indexes serve #{name} #{each.join(' and ')}, and no one build of it on every architecture"
    end

    # The versions of this package the index +body+ lists. Alpine serves
    # an index as two gzip members, the signature's tar entry and then
    # the index's, so the members are read as one stream.
    private def versions(body, url)
      index = nil
      Gem::Package::TarReader.new(StringIO.new(Zlib::GzipReader.zcat(StringIO.new(body)))).each do |entry|
        index = entry.read if entry.full_name == "APKINDEX"
      end
      raise Error, "#{url} holds no APKINDEX" unless index

      index.split(/\n\n+/).filter_map { |block| block[/^V:(.+)$/, 1] if block[/^P:(.+)$/, 1] == name }
    rescue Zlib::Error, Gem::Package::Error => e
      raise Error, "#{url} is no Alpine index: #{e.message}"
    end
  end

  # The toolset file of a GitHub-hosted runner image (actions/runner-images,
  # images/macos/toolsets), which the image's build reads to install each
  # Xcode, and so tells which Xcodes the build gives the Simulator rubies
  # CI's iOS checks boot a device of (tasks/mobile_parity/ios.rb takes the
  # newest iOS ruby, and an iPhone and an iPad of it). The readme beside
  # the image lists what is installed, but its Simulators table lists each
  # ruby by its iOS version, and none by the Xcode whose installation
  # downloaded it, which only the toolset says.
  class ImageToolset < Data.define(:url, :arch)
    # The versions of +versions+ for which the image build downloads no
    # iOS ruby, each with the reason, reading the file +body+. The
    # build (images/macos/scripts/helpers/Xcode.Installer.psm1,
    # Install-XcodeAdditionalSimulatorRuntimes) reads an Xcode's
    # install_runtimes as "default" for every platform's rubies,
    # "none" for none, and a list of platforms for each one's, where an
    # iOS entry of "skip" downloads none of iOS's.
    def withheld(versions, body)
      installs = installs(body)
      versions.to_h do |version|
        reason = if !installs.key?(version) then "#{file} lists no Xcode #{version}"
        elsif !ios?(installs[version]) then "#{file} has the image download no iOS Simulator runtime for Xcode #{version} (install_runtimes: #{JSON.generate(installs[version])})"
        end
        [version, reason]
      end.compact
    end

    # The install_runtimes of each Xcode the file's +arch+ lists, by its
    # link, the version the readme gives it.
    private def installs(body)
      listed = JSON.parse(body).dig("xcode", arch, "versions")
      raise Error, "#{url} lists no #{arch} Xcodes" unless listed.is_a?(Array)

      listed.to_h { |xcode| [xcode.fetch("link"), xcode["install_runtimes"]] }
    rescue JSON::ParserError => e
      raise Error, "#{url} answered with no JSON: #{e.message}"
    end

    private def ios?(runtimes)
      runtimes == "default" || (runtimes.is_a?(Array) && runtimes.any? { |each| each.is_a?(Hash) && Array(each["iOS"]).any? { |version| version != "skip" } })
    end

    private def file = File.basename(URI(url).path)
  end

  # Where one input is released, as inputs/upstreams.yml says.
  class Upstream < Data.define(:name, :pins, :field, :current, :url, :pattern, :line, :ships, :hold, :package, :modified,
    :msys2, :reverted, :toolset, :follows)
    # How many releases GitHub lists on one page at most.
    PAGE = 100

    # The upstream inputs/upstreams.yml names +name+ with +entry+, and
    # the hold +reverted+ that file's reverted gives it, if any; and, for
    # a calling repository's pin that follows build-tools' own, the
    # version +follows+ that build-tools' pin holds.
    def self.from(name, entry, reverted = nil, follows: nil)
      if (repository = entry["github"])
        url = "https://api.github.com/repos/#{repository}/releases?per_page=#{PAGE}"
        pattern = entry.fetch("tag")
      elsif (url = entry["apk"])
        pattern = "\\A\\z"
      elsif entry["databases"]
        url = entry.fetch("databases").values.first
        pattern = "\A\z"
      else
        url = entry.fetch("page")
        pattern = entry.fetch("pattern")
      end
      current = entry["current"] && Regexp.new(entry["current"])
      new(name:, pins: entry.fetch("pins"), field: entry.fetch("field", "version"), current:, url:,
        pattern: Regexp.new(pattern, Regexp::MULTILINE), line: entry["line"], ships: entry.fetch("ships", true), hold: entry["hold"],
        package: entry["package"] && AlpinePackage.new(name: entry["package"], indexes: AlpinePackage.indexes(url, entry)),
        modified: entry.fetch("modified", false),
        msys2: entry["databases"] && Msys2Set.from(entry), reverted:,
        toolset: entry["toolset"] && ImageToolset.new(**entry["toolset"].transform_keys(&:to_sym)), follows:)
    end

    # The version inputs/licenses.yml names for the pin at +version+:
    # an Alpine package's upstream version, since the license map
    # describes the code and a rebuild changes none of it.
    def released(version)
      package ? AlpinePackage.upstream(version) : version
    end

    # Whether the versions come from GitHub's list of releases.
    def github?
      url.start_with?("https://api.github.com/")
    end

    # Every version the upstream's answer +body+ lists, for a pin that
    # holds +current+.
    def versions(body, current = nil)
      found = github? ? tags(body, current) : body.scan(pattern).map { |match| match[pattern.names.index("version")] }
      raise Error, "#{url} lists no version that #{pattern.source} matches" if found.empty?

      found.uniq
    end

    # The URL of each release's tarball in the answer +body+, from the
    # pattern's url capture, for an upstream that is dated by its files
    # (modified).
    def tarballs(body)
      body.to_enum(:scan, pattern).to_h { Regexp.last_match.values_at(:version, :url) }
    end

    # The day each version the answer +body+ lists came out, as GitHub
    # dates a release; a page dates none.
    def dates(body, current = nil)
      return {} unless github?

      releases(body, current).to_h { |version, release| [version, release["published_at"]&.slice(0, 10)] }.compact
    end

    private def tags(body, current)
      releases(body, current).map(&:first)
    end

    # The releases of +body+ the watch takes, each with its version: no
    # draft, and no release GitHub marks as a prerelease unless the pin is
    # a prerelease too.
    private def releases(body, current)
      JSON.parse(body).reject { |release| release["draft"] }.filter_map do |release|
        version = release.fetch("tag_name")[pattern, "version"] or next
        next if release["prerelease"] && !(current && prerelease?(current))

        [version, release]
      end
    rescue JSON::ParserError => e
      raise Error, "#{url} answered with no JSON: #{e.message}"
    end

    private def prerelease?(version)
      Gem::Version.new(version.tr("-", ".")).prerelease?
    rescue ArgumentError
      false
    end
  end

  # Fetches an upstream's answer over HTTPS, following redirects, with
  # the token for GitHub's API when there is one (a public listing needs
  # none, but an anonymous caller gets 60 requests an hour).
  class Fetch
    # How many redirects one request follows.
    REDIRECTS = 5

    # How many pages of one list pages reads at most, which no list the
    # watches read comes near: libffi's security advisories, the most
    # numerous, filled two pages of 100 on 2026-12-08.
    PAGES = 20

    # A fetch that sends +token+ to +api+, which is GitHub's API, and to
    # no other host, gives up on a connection after +timeout+ seconds,
    # and finds the programs it unpacks with on the PATH of +env+.
    def initialize(token: nil, timeout: 30, api: "api.github.com", env: ENV)
      @token = token
      @timeout = timeout
      @api = api
      @env = env
    end

    # The body +url+ answers with.
    def call(url)
      get(url, &:body)
    end

    # The body +url+ answers with to a POST of the JSON +json+, as OSV's
    # API is asked.
    def post(url, json)
      get(url, verb: Net::HTTP::Post, body: json, &:body)
    end

    # The body of each page of +url+'s answer, in order, following each
    # page's link to the next, as GitHub's API pages a list by a cursor
    # it gives only in the Link header ("Using pagination in the REST
    # API", docs.github.com); at most PAGES of them.
    def pages(url)
      bodies = []
      while url
        raise Error, "#{bodies.size} pages of #{url} and still more" if bodies.size == PAGES

        body, link = get(url) { |response| [response.body, response["link"]] }
        bodies << body
        url = link.to_s[/<([^>]+)>;\s*rel="next"/, 1]
      end
      bodies
    end

    # The Last-Modified header of the file at +url+, from one HEAD
    # request, which follows redirects as a GET does; an error when the
    # answer has none, since nothing else dates the file.
    def last_modified(url)
      get(url, verb: Net::HTTP::Head) { |response| response["last-modified"] } or raise Error, "#{url} sent no Last-Modified"
    end

    # The SHA-256 of the file at +url+, read as it downloads and never
    # kept, for an upstream that records none of its own.
    def sha256(url)
      get(url) do |response|
        digest = Digest::SHA256.new
        response.read_body { |chunk| digest << chunk }
        digest.hexdigest
      end
    end

    # The bytes the Zstandard-compressed file at +url+ holds, as MSYS2
    # serves its package databases, unpacked by zstd, or where no zstd
    # is, by 7-Zip's 7zz, which mise.toml pins.
    def zstd(url)
      Dir.mktmpdir("pin-watch") do |folder|
        bytes, status = Open3.capture2(@env.to_h, *decompress(download(url, folder)), binmode: true)
        raise Error, "#{url} is no Zstandard file" unless status.success?

        bytes
      end
    end

    private def download(url, folder)
      path = File.join(folder, "download")
      get(url) { |response| File.open(path, "wb") { |file| response.read_body { |chunk| file.write(chunk) } } }
      path
    end

    private def get(url, redirects = REDIRECTS, verb: Net::HTTP::Get, body: nil, &read)
      uri = URI(url)
      Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: @timeout, read_timeout: @timeout) do |http|
        http.request(request(uri, verb, body)) do |response|
          return read.call(response) if response.is_a?(Net::HTTPSuccess)
          return get(URI.join(url, response["location"]).to_s, redirects - 1, verb:, body:, &read) if response.is_a?(Net::HTTPRedirection) && redirects.positive?

          raise Error, "#{url} answered #{response.code}#{spent(response)}"
        end
      end
    rescue SystemCallError, IOError, SocketError, Timeout::Error, OpenSSL::SSL::SSLError => e
      raise Error, "#{url} could not be read: #{e.message}"
    end

    # Why GitHub's API refused, when it was its rate limit: a 403 or 429
    # with x-ratelimit-remaining 0 ("Rate limits for the REST API",
    # docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api),
    # which is not a missing release, and which a token lifts from the
    # 60 requests an hour an anonymous caller gets.
    private def spent(response)
      return "" unless %w[403 429].include?(response.code) && response["x-ratelimit-remaining"] == "0"

      reset = Time.at(Integer(response["x-ratelimit-reset"], exception: false) || 0).utc.iso8601
      anonymous = ", and it was asked with no token (GITHUB_TOKEN), which GitHub allows 60 requests an hour" unless @token && !@token.empty?
      ": its rate limit for this caller is spent until #{reset}#{anonymous}"
    end

    private def decompress(archive)
      if (zstd = LintFiles.which("zstd", @env)) then [zstd, "-dc", "--long=31", archive]
      elsif (sevenzip = LintFiles.which("7zz", @env)) then [sevenzip, "x", "-so", "-bd", archive]
      else raise Error, "unpacking #{archive} needs zstd or 7-Zip's 7zz on PATH"
      end
    end

    private def request(uri, verb, body = nil)
      request = verb.new(uri)
      request["User-Agent"] = "Outfit pin watch (https://github.com/outfit-rb/build-tools)"
      if body
        request["Content-Type"] = "application/json"
        request.body = body
      end
      if uri.host == @api
        request["Accept"] = "application/vnd.github+json"
        request["Authorization"] = "Bearer #{@token}" if @token && !@token.empty?
      end
      request
    end
  end

  # What the watch asked upstreams, each URL once: their answers' bodies,
  # the days their files were last modified, and the bytes a
  # Zstandard-compressed file unpacks to.
  Asked = Data.define(:bodies, :days, :unpacked)

  # The watch of the pins of the checkout at +root+, of the upstreams
  # that the checkout of outfit-rb/build-tools at +tools+ lists, but
  # those named in +leave+. In a calling repository's checkout, a pin
  # whose version build-tools' own files name (PinWatch.coded?) follows
  # build-tools' own pin, and an upstream none of whose pins the checkout
  # holds is left out: a caller's pins declare what its rubies are built
  # from. Build-tools' own pins are the full set, so a missing one is an
  # error there.
  def self.load(root, tools: root, leave: [])
    sources = YAML.safe_load_file(File.join(root, "inputs/sources.yml"))
    file = YAML.safe_load_file(File.join(tools, "inputs/upstreams.yml"))
    holds = file["reverted"] || {}
    own = load(tools) unless own?(root, tools)
    entries = file.fetch("watched")
    entries = declared(entries, sources) if own
    upstreams = watched(entries, sources).filter_map do |name, entry|
      next if leave.include?(name)

      follows = own.current(own.upstreams.find { |upstream| upstream.name == name }) if own && coded?(entry)
      Upstream.from(name, entry, holds[name], follows:)
    end
    new(sources:, upstreams:, unwatched: file.fetch("unwatched"))
  end

  # Whether +root+ is the checkout of outfit-rb/build-tools at +tools+,
  # whose pins are its own, rather than a calling repository's.
  def self.own?(root, tools)
    File.expand_path(root) == File.expand_path(tools)
  end

  # The keys of an upstream's entry that list files of outfit-rb/build-tools'
  # own beside the pins, which a calling repository holds none of.
  OWN_FILES = %w[also fixtures verified].freeze

  # Whether build-tools' own code names the version of the pins of
  # +entry+, an upstream's entry, beside them (also), as mise.toml's
  # Rust builds the Android ruby: the code then builds that version, and
  # a calling repository's pin follows build-tools'.
  def self.coded?(entry)
    entry.key?("also")
  end

  # +entry+, an upstream's entry, as it moves the pins of a calling
  # repository whose license map is +map+: without the files of
  # build-tools' own that name the version (OWN_FILES), and without the
  # license entries that the map lacks (licenses, licensed, and release's
  # licenses). The map lists what the caller's rubies hold, and a release
  # of build-tools can list an entry for code that they don't yet.
  def self.calling(entry, map)
    ids = map.fetch("components").map { |component| component.fetch("id") }
    entry.except(*OWN_FILES).to_h do |key, value|
      case key
      when "licenses" then [key, value & ids]
      when "licensed" then [key, value.slice(*ids)]
      when "release" then [key, calling(value, map)]
      else [key, value]
      end
    end
  end

  # The license map of the checkout at +root+, as PinWatch.calling takes
  # it.
  def self.license_map(root)
    YAML.safe_load_file(File.join(root, "inputs/licenses.yml"))
  end

  # The upstreams of inputs/upstreams.yml's +entries+, by name, of which
  # +sources+ holds a pin.
  def self.declared(entries, sources)
    entries.select { |_, entry| entry.fetch("pins").any? { |pin| sources.dig(*pin.split(".")) } }
  end

  # The watched upstreams of inputs/upstreams.yml's +entries+, by name,
  # each entry with apk made one upstream for each package of the mapping
  # +sources+ holds at its pin, named for that package's path there, with
  # what the entry's packages say of that package.
  def self.watched(entries, sources)
    entries.flat_map do |name, entry|
      path = entry.fetch("pins").first
      held = sources.dig(*path.split(".")) if entry["apk"]
      next [[name, entry]] unless held

      packages = entry.fetch("packages", {})
      held.keys.map do |package|
        each = entry.except("packages").merge("pins" => ["#{path}.#{package}"], "package" => package, "names" => ["Alpine's #{package}", package])
        ["#{path}.#{package}", each.merge(packages.fetch(package, {}))]
      end
    end.to_h
  end

  # Every component of inputs/sources.yml, as a dotted path: each mapping
  # that has a version, and each plain value that stands beside no
  # version, as mobile.xcode does.
  def components(node = sources, path = [])
    node.flat_map do |key, value|
      here = [*path, key]
      if !value.is_a?(Hash) || value.key?("version") then [here.join(".")]
      else components(value, here)
      end
    end
  end

  # The components that neither a watched upstream nor the unwatched list
  # names.
  def unaccounted
    components - upstreams.flat_map(&:pins) - unwatched.keys
  end

  # The status the watch exits with for +report+: 1 when an upstream
  # could not be read, a held pin is overdue, or a pin's line has ended,
  # since a person is needed; else 3 when a pin is behind, for the move;
  # and else 0.
  def self.exit_status(report)
    statuses = report.map(&:status)
    if statuses.intersect?(%i[error overdue ended]) then 1
    elsif statuses.include?(:newer) then 3
    else 0
    end
  end

  # Runs the command with +argv+, as the comment at the end of this file
  # describes it, asking +fetch+ for upstreams' answers on +today+, and
  # reading the upstreams of the checkout of outfit-rb/build-tools at
  # +tools+. Prints each finding on +out+, and returns the exit status
  # (PinWatch.exit_status).
  def self.main(argv, fetch: Fetch.new(token: ENV.fetch("GITHUB_TOKEN", nil)), tools: File.expand_path("..", __dir__),
    today: Date.today, out: $stdout
  )
    args = argv.dup
    root = (index = args.index("--caller")) ? File.expand_path(args.slice!(index, 2).last) : tools
    leave = []
    leave << args.slice!(index, 2).last while (index = args.index("--leave"))
    report = load(root, tools:, leave:).run(fetch, today:)
    File.write(args[0], JSON.pretty_generate(report.map(&:to_h))) if args[0]
    report.each { |finding| out.puts finding.summary }
    exit_status(report)
  end

  # Whether a pin behind since +since+, the day its oldest newer release
  # came out, has been behind for longer than HELD_DAYS on +today+; never
  # when its upstream dates no release.
  def self.overdue?(since, today)
    !since.nil? && today - Date.iso8601(since) > HELD_DAYS
  end

  # What each upstream has released, asking +fetch+ once for each URL, as
  # it stands on +today+.
  def run(fetch, today: Date.today)
    asked = Asked.new(bodies: Hash.new { |cache, url| cache[url] = fetch.call(url) },
      days: Hash.new { |cache, url| cache[url] = day(fetch.last_modified(url), url) },
      unpacked: Hash.new { |cache, url| cache[url] = fetch.zstd(url) })
    upstreams.map { |upstream| find(upstream, asked, today) }
  end

  # The version the pins of +upstream+ hold.
  def current(upstream)
    values = upstream.pins.map { |pin| version_of(upstream, pin) }.uniq
    raise Error, "#{upstream.pins.join(', ')} hold different versions: #{values.join(', ')}" unless values.one?

    values.first
  end

  private def find(upstream, asked, today)
    current = current(upstream)
    return finding(upstream, current:, newer: (upstream.follows if newer?(upstream.follows, current))) if upstream.follows
    return finding(upstream, current:, newer: upstream.package.newer(current) { |url| asked.bodies[url] }) if upstream.package
    return finding(upstream, current:, newer: upstream.msys2.newer(pinned(upstream), today) { |url| asked.unpacked[url] }) if upstream.msys2

    body = asked.bodies[upstream.url]
    newer = upstream.versions(body, current).select { |version| newer?(version, current) }
    withheld = toolset_withheld(upstream, newer, asked)
    newer -= withheld.keys
    in_line, beyond = newer.partition { |version| same_line?(upstream, version, current) }
    dates = upstream.dates(body, current)
    # An upstream that dates no release in its listing is dated by its
    # files: each newer release in the line by its tarball's Last-Modified.
    dates = upstream.tarballs(body).slice(*in_line).transform_values { |tarball| asked.days[tarball] } if upstream.modified
    since = dates.values_at(*in_line).compact.min
    quiet = Quiet.from(dates) { |version| place(upstream, version, current) } if upstream.line && in_line.empty? && beyond.any?
    finding(upstream, current:, newer: newest(in_line), beyond: newest(beyond), since:, overdue: PinWatch.overdue?(since, today),
      last: quiet&.last&.iso8601, ended: quiet&.ended?(today) || false, withheld: above(withheld, newest(newer)))
  rescue Error => e
    finding(upstream, current:, error: e.message)
  end

  # The versions of +newer+ that the upstream's toolset gives no iOS
  # ruby, each with why, asking +asked+ for the toolset.
  private def toolset_withheld(upstream, newer, asked)
    upstream.toolset ? upstream.toolset.withheld(newer, asked.bodies[upstream.toolset.url]) : {}
  end

  # The withheld versions newer than +taken+, the version the watch takes;
  # one older is no news, since the watch would not take it anyway.
  private def above(withheld, taken)
    taken ? withheld.select { |version, _| gem_version(version) > gem_version(taken) } : withheld
  end

  # The mapping inputs/sources.yml holds at the one pin of +upstream+.
  private def pinned(upstream) = sources.dig(*upstream.pins.first.split("."))

  # The day, as an ISO 8601 date, of +header+, a Last-Modified header of
  # the file at +url+ (an HTTP date, always GMT).
  private def day(header, url)
    Time.httpdate(header).utc.to_date.iso8601
  rescue ArgumentError
    raise Error, "#{url} sent a Last-Modified that is no HTTP date: #{header}"
  end

  # A reverted move's hold (Upstream#reverted) keeps the pin from the
  # release that move took it to, and from no other: a newer release
  # clears it, and apk's versions have no order to say which is newer.
  private def finding(upstream, current: nil, newer: nil, beyond: nil, error: nil, since: nil, overdue: false, held: upstream.hold,
    last: nil, ended: false, withheld: {}
  )
    reverted = upstream.reverted if newer && upstream.reverted&.fetch("version").to_s == newer
    Finding.new(name: upstream.name, pins: upstream.pins, ships: upstream.ships, current:, newer:, beyond:, error:,
      held:, since:, overdue:, reverted:, last:, ended:, withheld:)
  end

  private def version_of(upstream, pin)
    value = sources.dig(*pin.split("."))
    raise Error, "inputs/sources.yml has no #{pin}" if value.nil?

    value = value.fetch(upstream.field) { raise Error, "#{pin} has no #{upstream.field}" } if value.is_a?(Hash)
    return value.to_s unless upstream.current

    value.to_s[upstream.current, "version"] or raise Error, "#{pin}'s #{upstream.field} #{value} does not match #{upstream.current.source}"
  end

  # A prerelease counts only toward the release it previews, so a pin of
  # Ruby 3.4.0's preview never moves to a preview of 3.5.0.
  private def newer?(version, current)
    candidate = gem_version(version)
    pinned = gem_version(current)
    return false if candidate.prerelease? && candidate.release != pinned.release

    candidate > pinned
  end

  private def same_line?(upstream, version, current)
    return true unless upstream.line

    place(upstream, version, current).zero?
  end

  # Whether the line of +version+ is older than the pin's, at +current+
  # (-1), the same (0), or newer (1).
  private def place(upstream, version, current)
    numbers(version).first(upstream.line) <=> numbers(current).first(upstream.line)
  end

  private def newest(versions)
    versions.max_by { |version| gem_version(version) }
  end

  private def numbers(version)
    gem_version(version).segments.take_while { |segment| segment.is_a?(Integer) }
  end

  # Dates (2026-03-19) and MSYS2's pkgrel (16.2.0-7) count as numbers,
  # and RubyGems reads 4.1.0.preview1 as the prerelease it is.
  private def gem_version(version)
    Gem::Version.new(version.tr("-", "."))
  rescue ArgumentError
    raise Error, "#{version} is not a version"
  end
end

require_relative "pin_watch/msys2_set"

# ruby tasks/pin_watch.rb [REPORT] [--caller DIR] [--leave NAME]...
# asks every upstream but each NAME left, prints what it found, writes it
# to REPORT as JSON, and exits as PinWatch.exit_status says: 0 when no
# pin is behind but those held in time, 3 when an upstream has a newer
# release in the line of a pin nobody holds, and 1 when one could not be
# read, a held pin has been behind for longer than PinWatch::HELD_DAYS,
# or a pin's line has ended (PinWatch::Quiet).
# With --caller DIR, the pins are those of the calling repository checked
# out at DIR, and the upstreams those this checkout of
# outfit-rb/build-tools lists.
exit PinWatch.main(ARGV) if $PROGRAM_NAME == __FILE__
