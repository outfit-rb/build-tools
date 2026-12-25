# frozen_string_literal: true

require "fileutils"
require_relative "changelog"
require_relative "pin_hold"
require_relative "pin_watch"
require_relative "ruby_builder/ca_bundle"
require_relative "../lib/outfit/error"

# Moves the pins the watch found behind to upstream's newer release.
#
# A pin is a version, the URL of each file, and each file's SHA-256, and
# its version is named again in a few files beside inputs/sources.yml:
# inputs/licenses.yml's entries for what the pin builds, a file a tool
# reads (mise.toml, the Gradle wrapper's properties), and the changelog
# of what the pins build, when the move is given one. This repository's
# CHANGELOG.md is for the callers of its workflows, so the pin watch
# (.github/scripts/pin-watch.sh) gives a move of its own pins none, and
# a move of a caller's pins the caller's changelog. A move rewrites
# all of them as text, so every comment stays, and takes each new
# SHA-256 from upstream's own record of it: GitHub's digest of a
# release asset, the .sha256 file beside a download, or the SHA-256
# beside each release in a listing, as crates.io's index has the
# SHA-256 of each crate, and Ruby's list that of each tarball. Only where the upstream records none does it
# download the file and compute it. A container image, pinned as
# REPOSITORY:TAG@sha256:DIGEST, moves its tag and takes each new digest
# from the registry's listing of that tag.
#
# An upstream inputs/upstreams.yml marks with hold is never moved: its
# reason says what a person has to do instead. A move to a newer release
# than the one a reverted move took the pin to clears that hold
# (tasks/pin_hold.rb).
#
#   move = PinMove.load(".", PinWatch::Fetch.new)
#   move.call(finding)   # => {"inputs/sources.yml" => "...", ...}
class PinMove
  # Something about a pin, or about what its upstream answers, that a
  # move cannot take as it is.
  class Error < StandardError; end

  # The keys of a mapping whose URL moves that the move knows how to
  # write: anything else in it, such as the SHA-256 of a file inside the
  # download, it would leave false.
  MOVED = %w[url sha256 mirrors].freeze

  # A container image pinned by tag and digest.
  IMAGE = /\A(?<repository>[^\s:@]+):(?<tag>[^\s@]+)@sha256:(?<digest>\h{64})\z/

  # The file that lists each upstream and its hold.
  UPSTREAMS = "inputs/upstreams.yml"

  # How a ruby makes the file it holds from the bytes of a pin's file, by
  # the name an upstream's made gives it.
  MAKERS = { "ca-bundle" => RubyBuilder::CaBundle.method(:pem) }.freeze

  # A file and its SHA-256 in an entry of inputs/licenses.yml, as text:
  # YAML reads a SHA-256 of digits alone as a number.
  RECORDED = /^ +"[^"\n]+": (\h{64})$/

  # What a move wrote: each file's text, by its path.
  attr_reader :texts

  # The move of the pins of the checkout at +root+, of the upstreams that
  # the checkout of outfit-rb/build-tools at +tools+ lists, asking
  # +fetch+ for upstreams' records, with each upstream's entry given its
  # hold, if it has one, as reverted, and each move of an input that
  # ships recorded in the checkout's file +changelog+, or in none when it
  # is nil. A calling repository's move writes its pins, license map, and
  # changelog alone (PinWatch.calling), and gives no entry a hold: the
  # list of holds is build-tools' file, which the caller doesn't hold.
  def self.load(root, fetch, changelog: nil, tools: root)
    file = YAML.safe_load_file(File.join(tools, UPSTREAMS))
    holds = file["reverted"] || {}
    entries = PinWatch.watched(file.fetch("watched"), YAML.safe_load_file(File.join(root, "inputs/sources.yml")))
    unless PinWatch.own?(root, tools)
      map = PinWatch.license_map(root)
      return new(root, entries.transform_values { |entry| PinWatch.calling(entry, map) }, fetch, changelog:)
    end

    new(root, entries.to_h { |name, entry| [name, entry.merge({ "reverted" => holds[name] }.compact)] }, fetch, changelog:)
  end

  # Runs the task with +argv+, as the comment below describes it, asking
  # +fetch+ for upstreams' records, and reading the upstreams of the
  # checkout of outfit-rb/build-tools at +tools+. Says on +out+ or +err+
  # what it did, and returns the exit status: 0 when it moved the pin, and
  # 1 when it could not.
  def self.main(argv, fetch: PinWatch::Fetch.new(token: ENV.fetch("GITHUB_TOKEN", nil)), tools: File.expand_path("..", __dir__),
    out: $stdout, err: $stderr
  )
    args = argv.dup
    root = (index = args.index("--caller")) ? File.expand_path(args.slice!(index, 2).last) : tools
    message = (index = args.index("--message")) && args.slice!(index, 2).last
    changelog = (index = args.index("--changelog")) && args.slice!(index, 2).last
    report, name = args
    finding = JSON.parse(File.read(report)).find { |each| each["name"] == name && each["status"] == "newer" }
    unless finding
      err.puts "#{report} does not find #{name} behind"
      return 1
    end

    moving = "#{name} #{finding['current']} -> #{finding['newer']}"
    move = load(root, fetch, changelog:, tools:)
    begin
      changed = move.call(finding)
    rescue Error, PinWatch::Error => e
      err.puts "failed   #{moving}: #{e.message}"
      return 1
    end
    move.save
    out.puts "moved    #{moving}: #{changed.keys.join(', ')}"
    File.write(message, move.message(finding)) if message
    0
  end

  # The move of the checkout at +root+, of the upstreams +entries+ gives,
  # by name, asking +fetch+ for their records, recording each move of an
  # input that ships in the checkout's file +changelog+, or in none when
  # it is nil.
  def initialize(root, entries, fetch, changelog: nil)
    @root = root
    @entries = entries
    @fetch = fetch
    @changelog = changelog
    @texts = {}
  end

  # Why the upstream named +name+ is moved by a person, or nil.
  def hold(name)
    @entries.fetch(name)["hold"]
  end

  # The names of the upstreams a move may change: those not held.
  def movable
    @entries.keys.reject { |name| hold(name) }
  end

  # Moves the pins of +finding+, a PinWatch::Finding or its report's
  # hash, from its current version to its newer one, in the texts this
  # move holds, and returns the files it changed.
  def call(finding)
    finding = finding.to_h
    name = finding.fetch("name")
    entry = @entries.fetch(name)
    upstream = PinWatch::Upstream.from(name, entry)
    from = finding.fetch("current")
    to = finding.fetch("newer")
    raise Error, "#{name} is held: #{hold(name)}" if hold(name)
    raise Error, "#{name}'s move to #{to} was reverted: #{entry['reverted']}" if entry.dig("reverted", "version").to_s == to

    before = @texts.dup
    changed = {}
    if upstream.msys2 then msys2(name, entry, upstream, from, to, changed)
    else versions(name, entry, upstream, from, to, changed)
    end
    write(UPSTREAMS, PinHold.render(read(UPSTREAMS), PinHold.listed(read(UPSTREAMS)).except(name)), changed) if entry["reverted"]
    changed
  rescue Error, PinWatch::Error
    @texts = before if before
    raise
  end

  # Moves the pins of +upstream+, named +name+ with +entry+, as the
  # release +to+ names them where +from+ named them.
  private def versions(name, entry, upstream, from, to, changed)
    parts(entry, upstream, from, to).each do |part, named, old, new|
      swaps = move_sources(named, part, old, new, changed)
      swaps = swaps.merge(made(part, held(part, changed)))
      licenses(part, named, old, new, swaps, changed)
      part.fetch("also", {}).each { |path, patterns| write(path, also(read(path), path, patterns, swaps, old, new), changed) }
      from, to = old, new
    end
    record(name, entry, from, to, changed)
  end

  # Moves MSYS2's set, +upstream+'s one pin, from the day +from+ to the
  # day +to+, as one: every package file to the build MSYS2's databases
  # name now (PinWatch::Msys2Set), with the SHA-256 its database records
  # and its signature's, downloaded and hashed; and each entry of the
  # license map that +entry+ says describes one package (licensed) to
  # that package's new version.
  private def msys2(name, entry, upstream, from, to, changed)
    pins = YAML.safe_load(read("inputs/sources.yml")).dig(*upstream.pins.first.split("."))
    newest = upstream.msys2.newest(pins) { |url| @fetch.zstd(url) }.values.reduce(:merge)
    entry.fetch("licensed", {}).each { |id, base| licensed(id, base, newest, changed) }
    moved = newest.reject { |path, package| path == package.path }
    text = rename(read("inputs/sources.yml"), upstream.pins.first.split("."), upstream, from, to)
    text = moved.reduce(text) do |result, (path, package)|
      signature = @fetch.sha256("#{upstream.msys2.mirror}/#{package.path}.sig")
      result.gsub(/^(\s+)#{Regexp.escape(path)}: \{sha256: \h{64}, signature: \h{64}\}$/) do
        "#{Regexp.last_match(1)}#{package.path}: {sha256: #{package.sha256}, signature: #{signature}}"
      end
    end
    write("inputs/sources.yml", text, changed)
    record(name, entry, from, to, changed)
  end

  # Moves the entry +id+ of the license map, which describes the MSYS2
  # package whose base is +base+, from the build the pins hold to the one
  # +newest+ takes it to, by the path each pin holds; each the same on
  # every platform, or else the move stops: one entry describes it on all.
  private def licensed(id, base, newest, changed)
    builds = newest.select { |_, package| package.base == base }
    raise Error, "MSYS2's set holds no package of #{base}, which #{id} describes" if builds.empty?

    old = builds.keys.map { |path| PinWatch::Msys2Set.file(path)[:version] }.uniq
    new = builds.values.map(&:version).uniq
    raise Error, "MSYS2's #{base} would differ between platforms (#{new.join(', ')}), and #{id} describes it on all" unless old.one? && new.one?

    return if old == new

    text = license(read("inputs/licenses.yml"), id, old.first, new.first)
    released = [old.first, new.first].map { |version| PinWatch::Msys2Set.released(version) }
    text = license(text, id, *released) unless released.uniq.one?
    write("inputs/licenses.yml", text, changed)
  end

  # The text of +path+ as this move has it.
  def read(path)
    @texts[path] ||= File.read(File.join(@root, path))
  end

  # The words CHANGELOG.md and messages name the upstream +name+ by.
  def title(name)
    Array(@entries.fetch(name)["names"]).first || name
  end

  # The commit message of the move of +finding+, as the pin watch commits
  # it: a subject in Conventional Commits' form; a body that says what
  # moved and why, wrapped at 72; the Pin-moved trailer, which names the
  # upstream and the release, for the hold a revert of the commit calls
  # for (tasks/pin_hold.rb).
  def message(finding)
    finding = finding.to_h
    name, from, to = finding.values_at("name", "current", "newer")
    body = "The pin watch found #{title(name)} behind upstream, at #{from}, and moved it with tasks/pin_move.rb, " \
      "which takes each SHA-256 from upstream's own record of it, and checked each new download against its " \
      "SHA-256. Trunk's next full run of CI proves the move, and a revert of the move holds the pin back " \
      "from #{to}."
    "chore: move #{title(name)} to #{to}\n\n#{body.gsub(/(.{1,72})(?:\s+|\z)/, "\\1\n")}\n" \
      "#{PinHold::MOVED}: #{name} #{to}\n"
  end

  # Writes every text this move changed into the checkout.
  def save
    @texts.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(@root, path)))
      (text.encoding == Encoding::BINARY) ? File.binwrite(File.join(@root, path), text) : File.write(File.join(@root, path), text)
    end
  end

  private def write(path, text, changed)
    @texts[path] = text
    changed[path] = text
  end

  # What one move rewrites, each part with its entry, its upstream, and
  # the versions it moves from and to: the version the watch compares,
  # and, for an upstream with release, the release name its URLs carry,
  # which the listing gives for the new version. CHANGELOG.md takes the
  # last.
  private def parts(entry, upstream, from, to)
    parts = [[entry, upstream, from, to]]
    release = entry["release"] or return parts

    named = upstream.with(field: release.fetch("field"), current: nil)
    pattern = Regexp.new(release.fetch("pattern").gsub("{version}", Regexp.escape(to)), Regexp::MULTILINE)
    name = @fetch.call(upstream.url)[pattern, "version"] or raise Error, "#{upstream.url} names no release of #{to}"
    sources = YAML.safe_load(read("inputs/sources.yml"))
    old = PinWatch.new(sources:, upstreams: [named], unwatched: {}).current(named)
    parts << [entry.except("release", "licenses", "also").merge(release.slice("licenses")), named, old, name]
  end

  private def move_sources(upstream, entry, from, to, changed)
    text = read("inputs/sources.yml")
    sources = YAML.safe_load(text)
    swaps = {}
    upstream.pins.each do |pin|
      text = rename(text, pin.split("."), upstream, from, to)
      node = sources.dig(*pin.split("."))
      urls(node).each { |mapping| swaps.merge!(swap(mapping, entry, upstream, from, to)) }
      images(node).each { |reference| swaps.merge!(retag(reference, from, to)) }
    end
    text = swaps.reduce(text) { |result, (old, new)| result.gsub(old, new) }
    check(text, upstream, to)
    write("inputs/sources.yml", text, changed)
    swaps
  end

  # The file a ruby holds from the file the entry's pin now names: that
  # file, or what the entry's made makes of it. Each of the entry's
  # fixtures, which a test writes where a ruby holds the file, and the
  # license audit holds to the SHA-256 the license map records, becomes
  # it. The pin's file must be the one whose SHA-256 the move has just
  # taken from upstream. Nil when the entry has neither fixtures nor
  # made.
  private def held(entry, changed)
    paths = entry.fetch("fixtures", [])
    return if paths.empty? && !entry["made"]

    pin = YAML.safe_load(read("inputs/sources.yml")).dig(*entry.fetch("pins").first.split("."))
    bytes = @fetch.call(pin.fetch("url")).b
    raise Error, "#{pin.fetch('url')} is not the file whose SHA-256 upstream records as #{pin.fetch('sha256')}" unless Digest::SHA256.hexdigest(bytes) == pin.fetch("sha256")

    bytes = MAKERS.fetch(entry["made"]).call(bytes).b if entry["made"]
    paths.each { |path| changed[path] = @texts[path] = bytes }
    bytes
  end

  # For an entry whose made makes the file a ruby holds, each SHA-256 the
  # license map records for a file of the entries of its licenses, with
  # that of +bytes+, the file made from the new pin: the move of the
  # pin's own SHA-256 leaves those, which are of what the old pin made.
  private def made(entry, bytes)
    return {} unless entry["made"]

    ids = entry.fetch("licenses", [])
    recorded = read("inputs/licenses.yml").split(/(?=^  - id: )/).select { |text| ids.any? { |id| text.start_with?("  - id: #{id}\n") } }
    recorded.flat_map { |text| text.scan(RECORDED).flatten }.to_h { |sha256| [sha256, Digest::SHA256.hexdigest(bytes)] }
  end

  # Every mapping under +node+ with a URL.
  private def urls(node)
    return [] unless node.is_a?(Hash)

    (node.key?("url") ? [node] : []) + node.values.flat_map { |value| urls(value) }
  end

  # Every container image reference under +node+, a string of the form
  # REPOSITORY:TAG@sha256:DIGEST, as a match with those three captures.
  private def images(node)
    return node.values.flat_map { |value| images(value) } if node.is_a?(Hash)

    match = IMAGE.match(node.to_s)
    match ? [match] : []
  end

  # The reference that replaces +reference+: the tag with the version
  # moved where it names the version, and the digest the registry gives
  # that tag now. A tag that names no version, such as debian:trixie-slim,
  # is one the registry moves to a new image under the same name, so the
  # pin's version is the day it was pushed, and its move is the digest
  # alone. An image's digest is the SHA-256 of its manifest, which only
  # the registry holds, so the registry's own record of the tag is asked.
  private def retag(reference, from, to)
    tag = reference[:tag].gsub(from, to)
    { reference.to_s => "#{reference[:repository]}:#{tag}@#{registry_digest(reference[:repository], tag)}" }
  end

  # The digest of +repository+'s +tag+, from quay.io's tag API or Docker
  # Hub's, the registries the pins name; another stops the move. A
  # repository named with no host is Docker Hub's, and one with no
  # namespace is an official image, in library/, as Docker reads them.
  private def registry_digest(repository, tag)
    host, path = repository.split("/", 2)
    host, path = "docker.io", repository unless path && host.match?(/[.:]/)
    return quay_digest(path, tag) if host == "quay.io"
    raise Error, "#{repository} is on no registry the move can ask for a digest (quay.io, Docker Hub)" unless host == "docker.io"

    namespace, name = path.include?("/") ? path.split("/", 2) : ["library", path]
    JSON.parse(@fetch.call("https://hub.docker.com/v2/namespaces/#{namespace}/repositories/#{name}/tags/#{tag}")).fetch("digest")
  end

  private def quay_digest(path, tag)
    url = "https://quay.io/api/v1/repository/#{path}/tag/?specificTag=#{tag}&onlyActiveTags=true"
    listed = JSON.parse(@fetch.call(url)).fetch("tags").find { |candidate| candidate.fetch("name") == tag }
    raise Error, "#{url} lists no tag #{tag}" unless listed

    listed.fetch("manifest_digest")
  end

  # The URL and SHA-256 that replace +mapping+'s, when its URL names the
  # version.
  private def swap(mapping, entry, upstream, from, to)
    url = mapping.fetch("url")
    return {} unless url.include?(from)

    stray = mapping.keys - MOVED - [upstream.field, "version"] - entry.fetch("keep", [])
    raise Error, "#{url} stands beside #{stray.join(', ')}, which a move cannot know" unless stray.empty?

    new_url = url.gsub(from, to)
    { url => new_url, **mirrors(mapping, from, to), mapping.fetch("sha256") => sha256(new_url, entry, upstream, to) }
  end

  # Each mirror of +mapping+ with the URL that replaces it. A mirror
  # serves the file the mapping's URL does, so it has to name the version.
  private def mirrors(mapping, from, to)
    mapping.fetch("mirrors", []).to_h do |mirror|
      next [mirror, mirror.gsub(from, to)] if mirror.include?(from)

      raise Error, "#{mirror} mirrors a file of #{from} and does not name that version, so a move cannot know what it becomes"
    end
  end

  # The SHA-256 of +url+, the release +to+'s file, from upstream's record
  # where it keeps one.
  private def sha256(url, entry, upstream, to)
    case entry.fetch("checksum", upstream.github? ? "github" : "download")
    when "github" then digest(url, upstream) || @fetch.sha256(url)
    when "beside" then @fetch.call("#{url}.sha256")[/\A\h{64}\b/] || raise(Error, "#{url}.sha256 holds no SHA-256")
    when "listed" then listed(entry, upstream, to)
    else @fetch.sha256(url)
    end
  end

  # The SHA-256 beside the release +to+ in the upstream's listing: the one
  # Ruby's list gives its tarball, or the one the entry's digest finds on
  # a page, with {version} for the release.
  private def listed(entry, upstream, to)
    body = @fetch.call(upstream.url)
    sha256 = if upstream.ruby then upstream.ruby.sha256(body, to)
    else body[Regexp.new(entry.fetch("digest").gsub("{version}", Regexp.escape(to))), "sha256"]
    end
    sha256 or raise Error, "#{upstream.url} lists no SHA-256 for #{to}"
  end

  # GitHub's listing escapes an asset's URL (LLVM's clang+llvm as
  # clang%2Bllvm), so URLs are compared as they read unescaped.
  private def digest(url, upstream)
    asset = JSON.parse(@fetch.call(upstream.url)).flat_map { |release| release.fetch("assets") }
      .find { |candidate| URI.decode_uri_component(candidate.fetch("browser_download_url")) == URI.decode_uri_component(url) }
    raise Error, "#{upstream.url} lists no asset #{url}" unless asset

    asset["digest"]&.delete_prefix("sha256:")
  end

  # +text+ with the version of the pin at +path+ moved: its line in the
  # pin's own block, so another pin that holds the same version is left,
  # and a comment after the value, as YAML reads one, stays.
  private def rename(text, path, upstream, from, to)
    lines = text.lines
    range = block(lines, path)
    key = Regexp.union(upstream.field, path.last)
    found = false
    range.each do |index|
      lines[index] = lines[index].sub(/\A(\s*(?:#{key}): (["']?))(\S*?)\2(\s+#.*)?$/) do
        head, quote, value, comment = Regexp.last_match.captures
        found = true if value.include?(from)
        "#{head}#{value.sub(from, to)}#{quote}#{comment}"
      end
    end
    raise Error, "inputs/sources.yml's #{path.join('.')} has no #{upstream.field} that names #{from}" unless found

    lines.join
  end

  # The lines of +path+'s block: from its key to the next line, not a
  # comment, indented no deeper than that key.
  private def block(lines, path)
    from = 0
    to = lines.size
    path.each_with_index do |key, depth|
      indent = "  " * depth
      start = (from...to).find { |index| lines[index].start_with?("#{indent}#{key}:") }
      raise Error, "inputs/sources.yml has no #{path.join('.')}" unless start

      stop = ((start + 1)...to).find { |index| lines[index] !~ /\A\s*(?:#|$)/ && lines[index][/\A */].size <= indent.size }
      from = start
      to = stop || to
    end
    from...to
  end

  # Raises unless the pins of +upstream+ in +text+ hold +to+.
  private def check(text, upstream, to)
    watch = PinWatch.new(sources: YAML.safe_load(text), upstreams: [upstream], unwatched: {})
    moved = watch.current(upstream)
    raise Error, "the move left #{upstream.pins.join(', ')} at #{moved}, not #{to}" unless moved == to
  rescue PinWatch::Error => e
    raise Error, e.message
  end

  # Moves the entries of inputs/licenses.yml that +entry+ names
  # (licenses) from the release +upstream+'s pin held at +from+ to the
  # one at +to+, with each URL and SHA-256 of +swaps+, and the evidence
  # its entry's evidence finds for each release. An Alpine package's
  # rebuild moves no entry, since the code is the same.
  private def licenses(entry, upstream, from, to, swaps, changed)
    old = upstream.released(from)
    new = upstream.released(to)
    return if old == new || !entry["licenses"]

    swaps = swaps.merge(evidence(entry.fetch("evidence"), old, new)) if entry["evidence"]
    entry.fetch("licenses").each { |id| write("inputs/licenses.yml", license(read("inputs/licenses.yml"), id, old, new, swaps), changed) }
  end

  # The evidence of the release +from+ and of +to+, each found by the
  # pattern of +spec+ in the record its url names for that release: a
  # string the license audit finds in what the release compiles, which
  # names no version, as the commit in the paths Rust's standard library
  # carries.
  private def evidence(spec, from, to)
    pattern = Regexp.new(spec.fetch("pattern"))
    old, new = [from, to].map do |version|
      url = spec.fetch("url").gsub("{version}", version)
      @fetch.call(url)[pattern, "evidence"] or raise Error, "#{url} holds nothing #{pattern.source} finds"
    end
    { old => new }
  end

  # +text+, inputs/licenses.yml, with the version moved in the entry
  # +id+, which is the only entry of that id (the license audit refuses
  # two): its version, its download, and the evidence its files hold,
  # and each SHA-256 of +swaps+ it records, as of a file the pin is.
  private def license(text, id, from, to, swaps = {})
    entries = text.split(/(?=^  - id: )/)
    moved = entries.map do |entry|
      next entry unless entry.start_with?("  - id: #{id}\n") && entry.include?(from)

      swaps.reduce(entry.gsub(from, to)) { |result, (old, new)| result.gsub(old, new) }
    end
    raise Error, "inputs/licenses.yml has no entry #{id} that names #{from}" if moved == entries

    moved.join
  end

  # +text+ of +path+ with each URL and SHA-256 the move replaced, and the
  # version each of +patterns+ captures.
  private def also(text, path, patterns, swaps, from, to)
    text = swaps.reduce(text) { |result, (old, new)| result.gsub(old, new) }
    patterns.reduce(text) do |result, pattern|
      raise Error, "#{path} has nothing #{pattern} matches with #{from}" unless result.match(Regexp.new(pattern))&.[](:version) == from

      result.sub(Regexp.new(pattern)) { |match| match.sub(from, to) }
    end
  end

  # Records the move of the upstream +name+, with +entry+, from +from+ to
  # +to+ in the changelog, when the move has one and what it pins ships.
  private def record(name, entry, from, to, changed)
    return unless @changelog && entry.fetch("ships", true)

    write(@changelog, Changelog.new(@changelog).moved(read(@changelog), title(name), from, to), changed)
  rescue Changelog::Error => e
    raise Error, e.message
  end
end

# ruby tasks/pin_move.rb REPORT NAME [--message FILE] [--changelog FILE] [--caller DIR]
# moves the pin NAME that the watch's REPORT found behind, says so, and
# writes the files it changed into the checkout; with --message, writes
# the move's commit message into FILE; with --changelog, records the move
# of an input that ships in FILE, a path in the checkout. It exits 1,
# saying why, when the pin could not be moved, and changes nothing then.
# A pin held for a person or held back by a reverted move is not in the
# report as behind.
# With --caller DIR, the pins are those of the calling repository checked
# out at DIR, and the upstreams those this checkout of
# outfit-rb/build-tools lists.
exit PinMove.main(ARGV) if $PROGRAM_NAME == __FILE__
