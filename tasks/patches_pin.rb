# frozen_string_literal: true

require "json"
require "open3"
require "yaml"
require_relative "changelog"
require_relative "pin_hold"
require_relative "pin_watch"
require_relative "tools_pin"

# A calling repository's submodule of outfit-rb/patches, and its move to
# the newest commit of patches' trunk whose CI passed.
#
# outfit-rb/patches publishes no releases and no tags: each push to its
# trunk is the newest work, and its CI runs bin/check on each push,
# which has git apply apply every platform's series to the Ruby release
# each line's source.yml pins. So the move takes the newest commit of
# trunk whose run of that CI passed, as a release job takes the newest
# commit whose CI finished green, and never trunk's tip before its CI
# has passed: a series that git can't apply would fail every build of
# the caller.
#
# The submodule is the one the caller's calls of rubies.yml give as
# their patches input, which is the one every ruby is built with, so
# the caller declares it once. The move changes the gitlink in the
# caller's index, which git commits with no checkout of the submodule.
#
#   pin = PatchesPin.load(".caller")      # nil for a caller that declares none
#   finding = pin.find(PinWatch::Fetch.new(token: ENV["GITHUB_TOKEN"]))
#   pin.move(".caller", finding) if finding.to
class PatchesPin
  # A submodule that can't be read, or a trunk with no commit to move to.
  class Error < StandardError; end

  # The repository the submodule pins.
  REPOSITORY = "outfit-rb/patches"

  # The name of the pin in a move's Pin-moved trailer and in the holds a
  # revert of one calls for (tasks/pin_hold.rb).
  NAME = "patches"

  API = "https://api.github.com/repos/#{REPOSITORY}"

  # The workflow of outfit-rb/patches that runs its bin/check on each push.
  CHECK = ".github/workflows/ci.yml"

  # Trunk's newest commits, newest first.
  TRUNK = "#{API}/commits?sha=trunk&per_page=100".freeze

  # The runs of CHECK on trunk that passed: newest first by when each
  # started, which a rerun of an older commit's run upsets, so a commit's
  # place on trunk orders them instead.
  PASSED = "#{API}/actions/workflows/#{File.basename(CHECK)}/runs?branch=trunk&status=success&per_page=100".freeze

  # The workflow a call of which gives the submodule as its patches.
  RUBIES = %r{\Aoutfit-rb/build-tools/\.github/workflows/rubies\.yml@}

  # What the move found: the submodule's path and commit, the commit it
  # moves to (nil when it stays), and a newer commit that passed CI which
  # a reverted move holds it back from.
  class Finding < Data.define(:path, :commit, :to, :held)
    # The commit's abbreviation, which a changelog says the pin moved from.
    def from = commit[0, 7]
  end

  # The path of the submodule in the caller, and the commit it pins.
  attr_reader :path, :commit

  # The submodule of the calling repository checked out at +root+ that
  # its workflows give rubies.yml, at the commit its HEAD pins; nil when
  # they give none, and every ruby is built with build-tools' own.
  def self.load(root)
    texts = Dir.glob(File.join(root, ToolsPin::WORKFLOWS, "*.{yml,yaml}")).to_h { |file| [file, File.read(file)] }
    path = declared(texts).first or return nil

    out, status = Open3.capture2("git", "-C", root, "ls-tree", "HEAD", "--", path)
    mode, kind, commit = out.split(/\s+/, 4)
    raise Error, "the calling repository's #{path}, which rubies.yml takes as its submodule of #{REPOSITORY}, is not a submodule" unless status.success? && mode == "160000" && kind == "commit"

    new(path, commit)
  end

  # The hold that the reverts on the history of the calling repository
  # checked out at +root+ keep on its submodule, as inputs/upstreams.yml's
  # reverted list gives one: the newest reverted move whose revert left
  # the submodule at the commit it pins now; nil when none did, or the
  # caller declares no submodule. Commits of patches have no order to
  # compare without patches' history, so a later move ends the hold.
  def self.hold(root)
    pin = load(root) or return nil
    PinHold.reverts(root, "HEAD").find { |revert| revert.name == NAME && pinned(root, revert.revert, pin.path) == pin.commit }&.to_h
  end

  # The paths of the submodules that the calls of rubies.yml in +texts+,
  # each workflow's text, give as their patches input: at most one, which
  # has to lie inside the caller.
  def self.declared(texts)
    paths = texts.values.flat_map do |text|
      (YAML.safe_load(text, aliases: true)&.fetch("jobs", nil) || {}).values.filter_map do |job|
        job.fetch("with", {})["patches"].to_s if job["uses"].to_s.match?(RUBIES)
      end
    end.reject(&:empty?).uniq.sort
    raise Error, "the calls of rubies.yml in #{ToolsPin::WORKFLOWS} name more than one submodule of #{REPOSITORY}: #{paths.join(', ')}" if paths.size > 1

    paths.each { |path| raise Error, "#{path} is not a path inside the calling repository" if path.start_with?("/") || path.include?("\\") || path.split("/").include?("..") }
  end

  # The submodule at +path+, which pins +commit+.
  def initialize(path, commit)
    @path = path
    @commit = commit
  end

  # What the submodule moves to, asking +fetch+ for GitHub's answers,
  # with the commits +held+ that reverted moves hold it back from.
  def find(fetch, held: [])
    trunk = list(fetch, TRUNK).map { |each| each.fetch("sha") }
    passed = list(fetch, PASSED, "workflow_runs").map { |run| run.fetch("head_sha") }
    newest = trunk.find { |sha| passed.include?(sha) } or
      raise Error, "none of the #{trunk.size} newest commits of #{REPOSITORY}' trunk passed its CI (#{CHECK})"
    found = Finding.new(path:, commit:, to: nil, held: nil)
    return found if newest == commit
    return found.with(held: newest) if held.include?(newest)
    # A commit trunk's newest don't hold is older than all of them, or
    # one that trunk's history no longer holds: either way behind.
    place = trunk.index(commit)
    return found if place && place <= trunk.index(newest)

    found.with(to: newest)
  end

  # Moves the submodule in the index of the checkout at +root+ to the
  # commit +finding+ moves it to.
  def move(root, finding)
    _, err, status = Open3.capture3("git", "-C", root, "update-index", "--cacheinfo", "160000,#{finding.to},#{finding.path}")
    raise Error, "git update-index failed: #{err}" unless status.success?
  end

  # The commit message of the move +finding+ says: a subject in
  # Conventional Commits' form, a body wrapped at 72, the Pin-moved
  # trailer, for the hold a revert of the commit calls for.
  def self.message(finding)
    to = finding.to[0, 7]
    body = "The pin watch found the submodule #{finding.path} at #{finding.from}, behind #{to}, the newest commit " \
      "of #{REPOSITORY}' trunk whose CI applied every series to the Ruby it pins, and moved the submodule to it. " \
      "It moves after the pin of #{ToolsPin::REPOSITORY} and before the other pins, so that CI builds each of " \
      "their moves with these patches."
    "chore: move #{REPOSITORY} to #{to}\n\n#{body.gsub(/(.{1,72})(?:\s+|\z)/, "\\1\n")}\n" \
      "#{PinHold::MOVED}: #{NAME} #{finding.to}\n"
  end

  # The commit the submodule at +path+ pins at the commit +ref+ of the
  # checkout at +root+.
  private_class_method def self.pinned(root, ref, path)
    out, _err, status = Open3.capture3("git", "-C", root, "rev-parse", "#{ref}:#{path}")
    out.chomp if status.success?
  end

  private def list(fetch, url, key = nil)
    answer = JSON.parse(fetch.call(url))
    key ? answer.fetch(key) : answer
  rescue JSON::ParserError => e
    raise Error, "#{url} answered with no JSON: #{e.message}"
  end

  # How a caller starts the task.
  USAGE = "ruby tasks/patches_pin.rb --caller DIR [--message FILE] [--changelog FILE]"

  # What `ruby tasks/patches_pin.rb` does with its command line +args+:
  # asks +fetch+ for GitHub's answers, says what it found on +out+ and
  # what went wrong on +err+, and returns the exit status the script ends
  # with.
  def self.main(args, fetch: PinWatch::Fetch.new(token: ENV.fetch("GITHUB_TOKEN", nil)), out: $stdout, err: $stderr)
    args = args.dup
    option = -> (name) { (index = args.index(name)) && args.slice!(index, 2).last }
    root = option.("--caller") or return usage(err)
    root = File.expand_path(root)
    message = option.("--message")
    changelog = option.("--changelog")
    return held(root, out) if args.delete("--held")

    pin = load(root) or return none(out)
    err.puts "Asking GitHub's API for #{REPOSITORY}' trunk and the runs of its CI"
    finding = pin.find(fetch, held: PinHold.reverts(root, "HEAD").select { |revert| revert.name == NAME }.map(&:version))
    out.puts report(finding)
    return 0 unless finding.to

    pin.move(root, finding)
    write_move(root, finding, message:, changelog:)
    3
  rescue Error, PinWatch::Error => e
    err.puts "error    #{NAME}: #{e.message}"
    1
  end

  private_class_method def self.usage(err)
    err.puts USAGE
    1
  end

  # Prints the hold of the submodule of the checkout at +root+, if it has one.
  private_class_method def self.held(root, out)
    hold = hold(root) and out.puts PinHold.line(NAME, hold)
    0
  end

  private_class_method def self.none(out)
    out.puts "current  #{NAME.ljust(18)} no call of rubies.yml gives a submodule of #{REPOSITORY} to move"
    0
  end

  private_class_method def self.report(finding)
    [
      "#{(finding.to ? 'newer' : 'current').ljust(8)} #{NAME.ljust(18)} #{finding.from}",
      finding.to && "-> #{finding.to[0, 7]} (#{finding.to})",
      finding.held && "held back: its move to #{finding.held[0, 7]} was reverted",
    ].compact.join(" ")
  end

  # Writes the commit message of the move +finding+ says into +message+,
  # a path, and its entry into the changelog +changelog+, a path in the
  # checkout at +root+, when they are given.
  private_class_method def self.write_move(root, finding, message:, changelog:)
    File.write(File.join(root, changelog), Changelog.new(changelog).moved(File.read(File.join(root, changelog)), REPOSITORY, finding.from, finding.to[0, 7])) if changelog
    File.write(message, message(finding)) if message
  end
end

# ruby tasks/patches_pin.rb --caller DIR [--message FILE] [--changelog FILE]
# finds the submodule of outfit-rb/patches that the calls of rubies.yml
# in the workflows of the calling repository checked out at DIR give as
# their patches, says what it found, and moves it, in DIR's index, to the
# newest commit of patches' trunk whose CI passed, writing the move's
# commit message into FILE with --message, and its entry into the
# changelog FILE, a path in the checkout, with --changelog. It exits 3
# when it moved the submodule, 0 when it stays or the caller declares
# none, and 1 when a person is needed: the submodule could not be read,
# or no commit of trunk's newest passed CI.
#
# ruby tasks/patches_pin.rb --caller DIR --held prints the submodule's
# hold, if it has one, as tasks/pin_hold.rb list prints each hold, and
# asks GitHub nothing.
exit PatchesPin.main(ARGV) if $PROGRAM_NAME == __FILE__
