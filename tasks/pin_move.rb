# frozen_string_literal: true

require "fileutils"
require_relative "pin_hold"
require_relative "pin_watch"
require_relative "ruby_snapshot"

# Moves the pins the watch found behind to upstream's newer release.
#
# A pin is a version, the URL of each file, and each file's SHA-256, and
# its version is named again in a few files beside runtime/sources.yml:
# runtime/licenses.yml's entries for what the pin builds, a file a tool
# reads (mise.toml, the Gradle wrapper's properties), and CHANGELOG.md.
# A move rewrites all of them as text, so every comment stays, and takes
# each new SHA-256 from upstream's own record of it: GitHub's digest of a
# release asset, or the .sha256 file beside a download. Only where the
# upstream records none does it download the file and compute it. A
# container image, pinned as REPOSITORY:TAG@sha256:DIGEST, moves its tag
# and takes each new digest from the registry's listing of that tag.
#
# An upstream runtime/upstreams.yml marks with hold is never moved: its
# reason says what a person has to do instead. A move to a newer release
# than the one a reverted move took the pin to clears that hold
# (tasks/pin_hold.rb).
#
# Ruby's master (snapshot in runtime/upstreams.yml) moves to the day's
# snapshot, downloaded and checked against the SHA-256 Ruby's index gives
# it, and pinned at the copy a pre-release of this repository keeps
# (RubySnapshot), since Ruby serves only the newest snapshot. The move
# says which copies to keep (keeps), and the workflow makes them.
#
#   move = PinMove.load(".", PinWatch::Fetch.new)
#   move.call(finding)   # => {"runtime/sources.yml" => "...", ...}
class PinMove
  # Something about a pin, or about what its upstream answers, that a
  # move cannot take as it is.
  class Error < StandardError; end

  # The keys of a mapping whose URL moves that the move knows how to
  # write: anything else in it, such as the SHA-256 of a file inside the
  # download, it would leave false.
  MOVED = %w[url sha256].freeze

  # A container image pinned by tag and digest.
  IMAGE = /\A(?<repository>[^\s:@]+):(?<tag>[^\s@]+)@sha256:(?<digest>\h{64})\z/

  # The file that lists each upstream and its hold.
  UPSTREAMS = "runtime/upstreams.yml"

  # What a move wrote, and the pre-releases a snapshot's move needs kept:
  # each a hash of the tag, the file, its title, and its notes.
  attr_reader :texts, :keeps

  # The move of the checkout at +root+, asking +fetch+ for upstreams'
  # records, with each upstream's entry given its hold, if it has one,
  # as reverted, and the keywords of PinMove.new.
  def self.load(root, fetch, **)
    file = YAML.safe_load_file(File.join(root, UPSTREAMS))
    holds = file["reverted"] || {}
    entries = PinWatch.watched(file.fetch("watched"), YAML.safe_load_file(File.join(root, "runtime/sources.yml")))
    new(root, entries.to_h { |name, entry| [name, entry.merge({ "reverted" => holds[name] }.compact)] }, fetch, **)
  end

  # +repository+ ("owner/name") keeps the snapshots of Ruby's master the
  # moves pin, and +cache+ (a DownloadCache, by default the computer's)
  # downloads them.
  def initialize(root, entries, fetch, repository: ENV.fetch("GITHUB_REPOSITORY", nil), cache: nil)
    @root = root
    @entries = entries
    @fetch = fetch
    @repository = repository
    @cache = cache
    @texts = {}
    @keeps = []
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
    if entry["snapshot"] then snapshot(entry, to, changed)
    elsif upstream.msys2 then msys2(name, entry, upstream, from, to, changed)
    elsif upstream.debs then debs(upstream, from, to, changed)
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
      fixtures(part, changed)
      licenses(part, named, old, new, swaps, changed)
      part.fetch("also", {}).each { |path, patterns| write(path, also(read(path), path, patterns, swaps, old, new), changed) }
      from, to = old, new
    end
    write("runtime/licenses.yml", linked(read("runtime/licenses.yml"), entry["linked"], to), changed) if entry["linked"]
    write("CHANGELOG.md", changelog(read("CHANGELOG.md"), title(name), from, to), changed) if entry.fetch("ships", true)
  end

  # Moves MSYS2's set, +upstream+'s one pin, from the day +from+ to the
  # day +to+, as one: every package file to the build MSYS2's databases
  # name now (PinWatch::Msys2Set), with the SHA-256 its database records
  # and its signature's, downloaded and hashed; and each entry of the
  # license map that +entry+ says describes one package (licensed) to
  # that package's new version.
  private def msys2(name, entry, upstream, from, to, changed)
    pins = YAML.safe_load(read("runtime/sources.yml")).dig(*upstream.pins.first.split("."))
    newest = upstream.msys2.newest(pins) { |url| @fetch.zstd(url) }.values.reduce(:merge)
    entry.fetch("licensed", {}).each { |id, base| licensed(id, base, newest, changed) }
    moved = newest.reject { |path, package| path == package.path }
    text = rename(read("runtime/sources.yml"), upstream.pins.first.split("."), upstream, from, to)
    text = moved.reduce(text) do |result, (path, package)|
      signature = @fetch.sha256("#{upstream.msys2.mirror}/#{package.path}.sig")
      result.gsub(/^(\s+)#{Regexp.escape(path)}: \{sha256: \h{64}, signature: \h{64}\}$/) do
        "#{Regexp.last_match(1)}#{package.path}: {sha256: #{package.sha256}, signature: #{signature}}"
      end
    end
    write("runtime/sources.yml", text, changed)
    write("CHANGELOG.md", changelog(read("CHANGELOG.md"), title(name), from, to), changed) if entry.fetch("ships", true)
  end

  # Moves a set of Debian packages, +upstream+'s one pin, from the day
  # +from+ to the day +to+, as one: every package file to the build the
  # archive's indexes name now (PinWatch::DebSet), with the SHA-256 the
  # index records. Nothing of such a set ships, so CHANGELOG.md is left
  # as it is.
  private def debs(upstream, from, to, changed)
    keys = upstream.pins.first.split(".")
    newest = upstream.debs.newest(YAML.safe_load(read("runtime/sources.yml")).dig(*keys)) { |url| @fetch.call(url) }
    moved = newest.values.reduce(:merge).reject { |path, package| path == package.filename }
    text = moved.reduce(rename(read("runtime/sources.yml"), keys, upstream, from, to)) do |result, (path, package)|
      result.gsub(/^(\s+)#{Regexp.escape(path)}: \h{64}$/) { "#{Regexp.last_match(1)}#{package.filename}: #{package.sha256}" }
    end
    write("runtime/sources.yml", snapshot_day(text, keys.first, to), changed)
  end

  # +text+ of runtime/sources.yml with the snapshot the set +name+ keeps
  # its files in (kept-pool, a snapshot.debian.org archive at a day) taken
  # to the end of the day +to+: a snapshot holds no build published after
  # its day, so one left at the day the set was first pinned could not
  # serve the builds a move brings. A set that keeps no such snapshot is
  # left as it is.
  private def snapshot_day(text, name, to)
    text.sub(%r{(^#{Regexp.escape(name)}:\n(?:[ \t]+.*\n)*?[ \t]+kept-pool: \S+/archive/debian/)\d{8}T\d{6}Z}) do
      "#{Regexp.last_match(1)}#{to.delete('-')}T235959Z"
    end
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

    text = license(read("runtime/licenses.yml"), id, old.first, new.first)
    released = [old.first, new.first].map { |version| PinWatch::Msys2Set.released(version) }
    text = license(text, id, *released) unless released.uniq.one?
    write("runtime/licenses.yml", text, changed)
  end

  # Moves the pins of Ruby's master that +entry+ names to the snapshot of
  # the day +to+ (its digits), which the index must still name: Ruby's
  # index names only its newest.
  private def snapshot(entry, to, changed)
    raise Error, "a snapshot is kept by the repository GITHUB_REPOSITORY names, and it names none" unless @repository

    downloads = cache
    day = RubySnapshot.parse(@fetch.call(entry.fetch("snapshot")))
    raise Error, "#{entry['snapshot']} names the snapshot of #{day.date}, not of #{to}" unless day.date.delete("-") == to

    path = downloads.fetch(day.url, day.sha256)
    revision = RubySnapshot.revision(path)
    kept = day.kept(@repository, revision)
    write("runtime/sources.yml", kept.pin(read("runtime/sources.yml")), changed)
    write("runtime/licenses.yml", kept.licenses(read("runtime/licenses.yml"), revision), changed)
    @keeps << keep(day, path, revision)
  rescue RubySnapshot::Error, Fledge::Error => e
    raise Error, e.message
  end

  private def keep(day, path, revision)
    notes = "Pinned input, not a Fledge release.\n\nRuby's master of #{day.date}, revision `#{revision}`, as " \
      "cache.ruby-lang.org served it, unchanged, with the SHA-256 `#{day.sha256}`. Ruby serves only the newest " \
      "snapshot there, so this release keeps it for the pins of `runtime/sources.yml` that name it.\n"
    {
"tag" => RubySnapshot.tag(day.date, revision),
"file" => path,
"title" => "Pinned input: Ruby's master of #{day.date}, #{revision}",
"notes" => notes,
}
  end

  private def cache
    @cache ||= begin
      require_relative "download_cache"
      DownloadCache.new
    end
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
  # for (tasks/pin_hold.rb); and the trailer every commit of Fledge's
  # carries (CONTRIBUTING.md).
  def message(finding)
    finding = finding.to_h
    name, from, to = finding.values_at("name", "current", "newer")
    body = "The pin watch found #{title(name)} behind upstream, at #{from}, and moved it with tasks/pin_move.rb, " \
      "which takes each SHA-256 from upstream's own record of it, and checked each new download against its " \
      "SHA-256. Trunk's next full run of CI proves the move, and the build cop reverts it if that run is red " \
      "because of it, after which the watch holds the pin back from #{to}."
    "chore: move #{title(name)} to #{to}\n\n#{body.gsub(/(.{1,72})(?:\s+|\z)/, "\\1\n")}\n" \
      "#{PinHold::MOVED}: #{name} #{to}\nProvenance: requested\n"
  end

  # Writes every text this move changed into the checkout.
  def save
    @texts.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(@root, path)))
      (text.encoding == Encoding::BINARY) ? File.binwrite(File.join(@root, path), text) : File.write(File.join(@root, path), text)
    end
  end

  private def write(path, text, changed)
    return if text == read(path)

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
    sources = YAML.safe_load(read("runtime/sources.yml"))
    old = PinWatch.new(sources:, upstreams: [named], unwatched: {}).current(named)
    parts << [entry.except("release", "licenses", "also").merge(release.slice("licenses", "also")), named, old, name]
  end

  private def move_sources(upstream, entry, from, to, changed)
    text = read("runtime/sources.yml")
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
    write("runtime/sources.yml", text, changed)
    swaps
  end

  # Replaces each file of the entry's fixtures with the file its pin now
  # names, which a test writes where a runtime holds that file, and the
  # license audit holds to the SHA-256 the pin records. The bytes must be
  # those the pin's SHA-256 records, which the move has just taken from
  # upstream.
  private def fixtures(entry, changed)
    paths = entry.fetch("fixtures", [])
    return if paths.empty?

    pin = YAML.safe_load(read("runtime/sources.yml")).dig(*entry.fetch("pins").first.split("."))
    bytes = @fetch.call(pin.fetch("url")).b
    raise Error, "#{pin.fetch('url')} is not the file whose SHA-256 upstream records as #{pin.fetch('sha256')}" unless Digest::SHA256.hexdigest(bytes) == pin.fetch("sha256")

    paths.each { |path| changed[path] = @texts[path] = bytes }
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
    moved = "#{reference[:repository]}:#{tag}@#{registry_digest(reference[:repository], tag)}"
    (moved == reference.to_s) ? {} : { reference.to_s => moved }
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

    member = entry["member"]
    stray = mapping.keys - MOVED - [upstream.field, "version"] - entry.fetch("keep", []) - (member ? [member, "file_sha256"] : [])
    raise Error, "#{url} stands beside #{stray.join(', ')}, which a move cannot know" unless stray.empty?

    new_url = url.gsub(from, to)
    swaps = { url => new_url, mapping.fetch("sha256") => sha256(new_url, entry, upstream) }
    return swaps unless member

    path = mapping.fetch(member).gsub(from, to)
    swaps.merge(mapping.fetch(member) => path, mapping.fetch("file_sha256") => @fetch.member_sha256(new_url, path))
  end

  # The SHA-256 of +url+, from upstream's record where it keeps one.
  private def sha256(url, entry, upstream)
    case entry.fetch("checksum", upstream.github? ? "github" : "download")
    when "github" then digest(url, upstream) || @fetch.sha256(url)
    when "beside" then @fetch.call("#{url}.sha256")[/\A\h{64}\b/] || raise(Error, "#{url}.sha256 holds no SHA-256")
    else @fetch.sha256(url)
    end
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
    raise Error, "runtime/sources.yml's #{path.join('.')} has no #{upstream.field} that names #{from}" unless found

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
      raise Error, "runtime/sources.yml has no #{path.join('.')}" unless start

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

  # Moves the entries of runtime/licenses.yml that +entry+ names
  # (licenses) from the release +upstream+'s pin held at +from+ to the
  # one at +to+, with each URL and SHA-256 of +swaps+, and the evidence
  # its entry's evidence finds for each release. An Alpine package's
  # rebuild moves no entry, since the code is the same.
  private def licenses(entry, upstream, from, to, swaps, changed)
    old = upstream.released(from)
    new = upstream.released(to)
    return if old == new || !entry["licenses"]

    swaps = swaps.merge(evidence(entry.fetch("evidence"), old, new)) if entry["evidence"]
    entry.fetch("licenses").each { |id| write("runtime/licenses.yml", license(read("runtime/licenses.yml"), id, old, new, swaps), changed) }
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

  # +text+, runtime/licenses.yml, with the version moved in the entry
  # +id+, which is the only entry of that id (the license audit refuses
  # two): its version, its download, and the evidence its files hold,
  # and each SHA-256 of +swaps+ it records, as of a file the pin is.
  private def license(text, id, from, to, swaps = {})
    entries = text.split(/(?=^  - id: )/)
    moved = entries.map do |entry|
      next entry unless entry.start_with?("  - id: #{id}\n") && entry.include?(from)

      swaps.reduce(entry.gsub(from, to)) { |result, (old, new)| result.gsub(old, new) }
    end
    raise Error, "runtime/licenses.yml has no entry #{id} that names #{from}" if moved == entries

    moved.join
  end

  # +text+, runtime/licenses.yml, with each entry +linked+ names moved to
  # the version of the library its pattern finds in the upstream's build
  # script at +to+.
  private def linked(text, linked, to)
    script = @fetch.call(linked.fetch("url").gsub("{version}", to))
    entries = YAML.safe_load(text).fetch("components")
    linked.except("url").reduce(text) do |result, (id, pattern)|
      found = script[Regexp.new(pattern), "version"] or raise Error, "#{linked.fetch('url')} names no version #{pattern} finds, at #{to}"
      old = entries.find { |entry| entry.fetch("id") == id }&.fetch("version")&.to_s or raise Error, "runtime/licenses.yml has no entry #{id}"
      (old == found) ? result : license(result, id, old, found)
    end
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

  # +text+, CHANGELOG.md, with the move under the unreleased changes:
  # a line already there for +title+ keeps the version it moved from,
  # since the next release's readers never had the one between.
  private def changelog(text, title, from, to)
    head = text.index("## [Unreleased]\n") or raise Error, "CHANGELOG.md has no [Unreleased] section"
    stop = text.index(/^## \[/, head + 1) || text.size
    section = text[head...stop]
    line = /^- #{Regexp.escape(title)} \S+, from (\S+)\.\n/
    section = if (earlier = section[line, 1]) then section.sub(line, entry(title, earlier, to))
    elsif section.include?("### Changed\n\n") then section.sub(/^### Changed\n\n(?:- .*\n)*/) { |list| list + entry(title, from, to) }
    else
      at = section.index(/^### (?:Deprecated|Removed|Fixed|Security)\n/) || section.size
      section.dup.insert(at, "### Changed\n\n#{entry(title, from, to)}\n")
    end
    text[0...head] + section + text[stop..].to_s
  end

  private def entry(title, from, to)
    "- #{title} #{to}, from #{from}.\n"
  end
end

# ruby tasks/pin_move.rb REPORT NAME [--message FILE] [--keep FILE]
# moves the pin NAME that the watch's REPORT found behind, says so, and
# writes the files it changed into the checkout; with --message, writes
# the move's commit message into FILE, and with --keep, the pre-releases
# it needs kept into FILE, as JSON. It exits 1, saying why, when the pin
# could not be moved, and changes nothing then. A pin held for a person
# or held back by a reverted move is not in the report as behind.
if $PROGRAM_NAME == __FILE__
  args = ARGV.dup
  message = (index = args.index("--message")) && args.slice!(index, 2).last
  keep = (index = args.index("--keep")) && args.slice!(index, 2).last
  report, name = args
  finding = JSON.parse(File.read(report)).find { |each| each["name"] == name && each["status"] == "newer" } or
    abort "#{report} does not find #{name} behind"
  moving = "#{name} #{finding['current']} -> #{finding['newer']}"
  move = PinMove.load(File.expand_path("..", __dir__), PinWatch::Fetch.new(token: ENV.fetch("GITHUB_TOKEN", nil)))
  begin
    changed = move.call(finding)
  rescue PinMove::Error, PinWatch::Error => e
    abort "failed   #{moving}: #{e.message}"
  end
  move.save
  puts "moved    #{moving}: #{changed.keys.join(', ')}"
  File.write(message, move.message(finding)) if message
  File.write(keep, JSON.generate(move.keeps)) if keep
end
