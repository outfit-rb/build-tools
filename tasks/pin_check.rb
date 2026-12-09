# frozen_string_literal: true

require "json"
require "open3"
require "tmpdir"
require "yaml"
require_relative "download_cache"
require_relative "pin_watch"

# The checks of a pin's move that need no run of CI, made before the
# pin watch commits the move to trunk, where trunk's next full run of CI
# proves the rest.
#
# A move takes each new SHA-256 from upstream's record of it, without
# downloading the file, and rewrites runtime/licenses.yml's entries for
# what the pin builds. So each file whose URL the move put in
# runtime/sources.yml is downloaded, into a folder of its own, and has
# to match its SHA-256, as every build that fetches it will require; and
# each entry of runtime/licenses.yml that runtime/upstreams.yml names for
# the pin (licenses, and release's licenses) has to name the release the
# pin moved to, as the license audit of every runtime built from it will
# require.
#
#   PinCheck.new(before:, after:, entry:, cache: DownloadCache.new(dir)).problems("3.8.1")
#   # => [] when the move passes
class PinCheck
  # The texts of runtime/sources.yml and runtime/licenses.yml before the
  # move and after it, as hashes of path to text; the pin's entry of
  # runtime/upstreams.yml; and a cache to download with
  # (DownloadCache#fetch).
  def initialize(before:, after:, entry:, cache:)
    @before = before
    @after = after
    @entry = entry
    @cache = cache
  end

  # What is wrong with the move to +to+, as sentences; none when it
  # passes.
  def problems(to)
    downloads + licenses(to).compact + verifications(to)
  end

  # Each component the entry's verified names that a verification
  # metadata file lacks at +to+. Gradle refuses an artifact its file has
  # no entry for, and a file records each system's artifacts, so only a
  # run on each system can seed it (tasks/gradle_dependencies.rb), which
  # a move on the watch's one runner can't.
  private def verifications(to)
    @entry.fetch("verified", {}).flat_map do |path, components|
      text = @after.fetch(path)
      components.reject { |component| text.include?(%(<component group="#{component.split(':').first}" name="#{component.split(':').last}" version="#{to}">)) }
        .map { |component| "#{path} has no entry for #{component} #{to}: seed it on Linux, macOS, and Windows with `ruby tasks/gradle_dependencies.rb seed STORE --write`, and land that before the move" }
    end
  end

  # Each file new to runtime/sources.yml, downloaded and checked.
  private def downloads
    old = pinned(YAML.safe_load(@before.fetch("runtime/sources.yml")))
    (pinned(YAML.safe_load(@after.fetch("runtime/sources.yml"))) - old).uniq.filter_map do |url, sha256|
      @cache.fetch(url, sha256)
      nil
    rescue Fledge::Error => e
      "#{url} is not the file whose SHA-256 the pin records as #{sha256}: #{e.message}"
    end
  end

  private def licenses(to)
    components = YAML.safe_load(@after.fetch("runtime/licenses.yml")).fetch("components").to_h { |component| [component.fetch("id"), component] }
    # The license map names an Alpine package's upstream version, as the
    # move writes it (PinWatch::Upstream#released).
    released = @entry["package"] ? PinWatch::AlpinePackage.upstream(to) : to
    named = @entry.fetch("licenses", []).map { |id| [id, released] }
    if (release = @entry["release"])
      name = YAML.safe_load(@after.fetch("runtime/sources.yml")).dig(*@entry.fetch("pins").first.split("."), release.fetch("field")).to_s
      named += release.fetch("licenses", []).map { |id| [id, name] }
    end
    named.map do |id, version|
      component = components[id] or next "runtime/licenses.yml has no entry #{id}"
      "runtime/licenses.yml's #{id} does not name #{version}" unless component.to_s.include?(version)
    end
  end

  # Every URL and SHA-256 +sources+ pins: those of its mappings; for an
  # MSYS2 set, each package's file and signature below the entry's
  # mirror; and for a set of Debian packages, each package's file below
  # its platform's archive. Both sets name their files by path alone.
  private def pinned(sources)
    return files(sources) + debs(sources) if @entry["suites"]
    return files(sources) unless (mirror = @entry["mirror"])

    packages = sources.dig(*@entry.fetch("pins").first.split(".")).except("version").values.reduce(:merge)
    files(sources) + packages.flat_map do |path, pin|
      [["#{mirror}/#{path}", pin.fetch("sha256")], ["#{mirror}/#{path}.sig", pin.fetch("signature")]]
    end
  end

  private def debs(sources)
    set = sources.dig(*@entry.fetch("pins").first.split("."))
    set.fetch("packages").flat_map do |platform, packages|
      packages.map { |path, sha256| ["#{set.fetch('archives').fetch(platform)}/#{path}", sha256] }
    end
  end

  # Every URL and SHA-256 of a mapping under the pins' +node+.
  private def files(node)
    return [] unless node.is_a?(Hash)

    here = (node.key?("url") && node.key?("sha256")) ? [node.values_at("url", "sha256")] : []
    here + node.values.flat_map { |value| files(value) }
  end
end

# ruby tasks/pin_check.rb REPORT NAME
# checks the move of the pin NAME, whose versions the watch's REPORT
# gives, in the checkout against its HEAD, which has not committed the
# move; it says what is wrong and exits 1 when anything is. Each file is
# downloaded into a folder of its own, and never taken from a download
# the move itself made, such as the snapshot of Ruby's master whose copy
# this repository keeps, which is downloaded back from that copy.
if $PROGRAM_NAME == __FILE__
  root = File.expand_path("..", __dir__)
  report, name = ARGV
  finding = JSON.parse(File.read(report)).find { |each| each["name"] == name } or abort "#{report} has no #{name}"
  paths = %w[runtime/sources.yml runtime/licenses.yml]
  before = paths.to_h do |path|
    text, status = Open3.capture2("git", "show", "HEAD:#{path}", chdir: root)
    abort "git show HEAD:#{path} failed" unless status.success?
    [path, text]
  end
  file = YAML.safe_load_file(File.join(root, "runtime/upstreams.yml"))
  entry = PinWatch.watched(file.fetch("watched"), YAML.safe_load_file(File.join(root, "runtime/sources.yml"))).fetch(name)
  after = (paths + entry.fetch("verified", {}).keys).to_h { |path| [path, File.read(File.join(root, path))] }
  problems = Dir.mktmpdir("pin-check") do |folder|
    PinCheck.new(before:, after:, entry:, cache: DownloadCache.new(folder)).problems(finding.fetch("newer"))
  end
  problems.each { |problem| warn "#{name}: #{problem}" }
  exit(problems.empty? ? 0 : 1)
end
