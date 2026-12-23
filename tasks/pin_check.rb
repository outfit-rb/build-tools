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
# downloading the file, and rewrites inputs/licenses.yml's entries for
# what the pin builds. So each file whose URL the move put in
# inputs/sources.yml is downloaded, into a folder of its own, and has
# to match its SHA-256, as every build that fetches it will require; and
# each entry of inputs/licenses.yml that inputs/upstreams.yml names for
# the pin (licenses, and release's licenses) has to name the release the
# pin moved to, as the license audit of every ruby built from it will
# require.
#
#   PinCheck.new(before:, after:, entry:, cache: DownloadCache.new(dir)).problems("3.8.1")
#   # => [] when the move passes
class PinCheck
  # The texts of inputs/sources.yml and inputs/licenses.yml before the
  # move and after it, as hashes of path to text; the pin's entry of
  # inputs/upstreams.yml; and a cache to download with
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
    downloads + licenses(to).compact
  end

  # Each file new to inputs/sources.yml, downloaded and checked.
  private def downloads
    old = pinned(YAML.safe_load(@before.fetch("inputs/sources.yml")))
    (pinned(YAML.safe_load(@after.fetch("inputs/sources.yml"))) - old).uniq.filter_map do |url, sha256, mirrors|
      @cache.fetch(url, sha256, mirrors: mirrors.to_a)
      nil
    rescue Outfit::Error => e
      "#{url} is not the file whose SHA-256 the pin records as #{sha256}: #{e.message}"
    end
  end

  private def licenses(to)
    components = YAML.safe_load(@after.fetch("inputs/licenses.yml")).fetch("components").to_h { |component| [component.fetch("id"), component] }
    # The license map names an Alpine package's upstream version, as the
    # move writes it (PinWatch::Upstream#released).
    released = @entry["package"] ? PinWatch::AlpinePackage.upstream(to) : to
    named = @entry.fetch("licenses", []).map { |id| [id, released] }
    if (release = @entry["release"])
      name = YAML.safe_load(@after.fetch("inputs/sources.yml")).dig(*@entry.fetch("pins").first.split("."), release.fetch("field")).to_s
      named += release.fetch("licenses", []).map { |id| [id, name] }
    end
    named.map do |id, version|
      component = components[id] or next "inputs/licenses.yml has no entry #{id}"
      "inputs/licenses.yml's #{id} does not name #{version}" unless component.to_s.include?(version)
    end
  end

  # Every URL and SHA-256 +sources+ pins, with the mirrors of one that
  # names them: those of its mappings, and for
  # an MSYS2 set, which names its files by path alone, each package's file
  # and signature below the entry's mirror.
  private def pinned(sources)
    return files(sources) unless (mirror = @entry["mirror"])

    packages = sources.dig(*@entry.fetch("pins").first.split(".")).except("version").values.reduce(:merge)
    files(sources) + packages.flat_map do |path, pin|
      [["#{mirror}/#{path}", pin.fetch("sha256")], ["#{mirror}/#{path}.sig", pin.fetch("signature")]]
    end
  end

  # Every URL and SHA-256 of a mapping under the pins' +node+.
  private def files(node)
    return [] unless node.is_a?(Hash)

    here = (node.key?("url") && node.key?("sha256")) ? [node.values_at("url", "sha256", "mirrors")] : []
    here + node.values.flat_map { |value| files(value) }
  end

  # A report or a checkout that the check can't be made from.
  class Error < StandardError; end

  # The sources and license map a move changes, whose texts the check
  # compares.
  PATHS = %w[inputs/sources.yml inputs/licenses.yml].freeze

  # What `ruby tasks/pin_check.rb` does with its command line +args+,
  # for the checkout of build-tools at +tools+: says on +err+ what is
  # wrong with the move, and returns the exit status, 0 when it passes
  # and 1 otherwise. +cache+ makes the DownloadCache for the folder it
  # is given.
  def self.main(args, tools:, err: $stderr, cache: DownloadCache.method(:new))
    args = args.dup
    root = (index = args.index("--caller")) ? File.expand_path(args.slice!(index, 2).last) : tools
    report, name = args
    finding = JSON.parse(File.read(report)).find { |each| each["name"] == name } or raise Error, "#{report} has no #{name}"
    before = before(root)
    entry = entry(root, tools, name)
    after = (PATHS + entry.fetch("verified", {}).keys).to_h { |path| [path, File.read(File.join(root, path))] }
    problems = Dir.mktmpdir("pin-check") do |folder|
      new(before:, after:, entry:, cache: cache.call(folder)).problems(finding.fetch("newer"))
    end
    problems.each { |problem| err.puts "#{name}: #{problem}" }
    problems.empty? ? 0 : 1
  rescue Error => e
    err.puts e.message
    1
  end

  # The pin +name+'s entry of the upstreams +tools+ lists, as it moves
  # the pins of the checkout at +root+.
  private_class_method def self.entry(root, tools, name)
    file = YAML.safe_load_file(File.join(tools, "inputs/upstreams.yml"))
    entry = PinWatch.watched(file.fetch("watched"), YAML.safe_load_file(File.join(root, "inputs/sources.yml"))).fetch(name)
    PinWatch.own?(root, tools) ? entry : PinWatch.calling(entry, PinWatch.license_map(root))
  end

  # The texts of PATHS at HEAD of the checkout at +root+, which has not
  # committed the move.
  private_class_method def self.before(root)
    PATHS.to_h do |path|
      text, err, status = Open3.capture3("git", "show", "HEAD:#{path}", chdir: root)
      raise Error, "git show HEAD:#{path} failed: #{err.strip}" unless status.success?

      [path, text]
    end
  end
end

# ruby tasks/pin_check.rb REPORT NAME
# checks the move of the pin NAME, whose versions the watch's REPORT
# gives, in the checkout against its HEAD, which has not committed the
# move; it says what is wrong and exits 1 when anything is. Each file is
# downloaded into a folder of its own, and never taken from a download
# the move itself made.
# With --caller DIR, the pins are those of the calling repository checked
# out at DIR, and the upstreams those this checkout of
# outfit-rb/build-tools lists.
exit PinCheck.main(ARGV, tools: File.expand_path("..", __dir__)) if $PROGRAM_NAME == __FILE__
