# frozen_string_literal: true

require "json"
require "rubygems"
require_relative "changelog"
require_relative "pin_hold"
require_relative "pin_watch"

# A calling repository's pin of outfit-rb/build-tools, and its move to
# build-tools' newest release.
#
# A caller pins build-tools by a commit: in the uses: line of each job
# that calls one of build-tools' reusable workflows, and in that call's
# ref, which names the commit the workflow checks build-tools out at.
# GitHub reads a uses: line before any job runs, so the pin can live in
# no other file. The move writes the commit of a release's tag in each
# place, with the release's version as a comment, as the callers pin
# every action, and moves only within the pin's line of releases: a
# release that breaks what a caller relies on changes what the caller
# declares, which a person does.
#
#   pin = ToolsPin.load(".caller")
#   finding = pin.find(PinWatch::Fetch.new(token: ENV["GITHUB_TOKEN"]))
#   pin.move(finding)   # => {".github/workflows/ci.yml" => "...", ...}
class ToolsPin
  # A pin that names no one commit, or a release that can't be read.
  class Error < StandardError; end

  # The repository the callers pin.
  REPOSITORY = "outfit-rb/build-tools"

  # The name of the pin in a move's Pin-moved trailer and in the holds a
  # revert of one calls for (tasks/pin_hold.rb).
  NAME = "build-tools"

  # GitHub's list of build-tools' releases, newest first; one page holds
  # far more than the pin's line needs.
  RELEASES = "https://api.github.com/repos/#{REPOSITORY}/releases?per_page=100".freeze

  # The tag Cutter gives each release.
  TAG = /\Av(?<version>\d+\.\d+\.\d+)\z/

  # A line that pins build-tools: a call of one of its workflows, with
  # the commit, and the version a move writes beside it.
  USES = %r{^\s*uses: #{Regexp.escape(REPOSITORY)}/\.github/workflows/[\w.-]+@(?<commit>\h{40})(?: # v(?<version>\d+\.\d+\.\d+))?\s*$}

  # Where a caller keeps its workflows.
  WORKFLOWS = ".github/workflows"

  # What the move found: the pin's commit, the release its comment names
  # (nil for a pin of no release), the newest release of its line to move
  # to and that release's commit (nil when it stays), the newest release
  # beyond its line, and a newer release a reverted move held it back
  # from.
  class Finding < Data.define(:commit, :current, :newer, :to, :beyond, :held)
    # The version a changelog says the pin moved from: its release, or
    # the commit's abbreviation for a pin of no release.
    def from = current || commit[0, 7]
  end

  # Each workflow's text in the checkout at +root+, by its path there.
  attr_reader :texts

  # The pin in the workflows of the checkout at +root+.
  def self.load(root)
    paths = Dir.glob(File.join(root, WORKFLOWS, "*.{yml,yaml}"))
    new(paths.to_h { |path| [path.delete_prefix("#{root}/"), File.read(path)] })
  end

  # The pin in +texts+, each workflow's text by its path.
  def initialize(texts)
    @texts = texts
  end

  # The numbers of +version+ that name its line: the first two before
  # 1.0.0, whose middle number Cutter raises for a breaking change, and
  # the first from 1.0.0 on.
  def self.line(version)
    numbers = Gem::Version.new(version).segments
    numbers.first.zero? ? numbers.first(2) : numbers.first(1)
  end

  # The hold that the reverts on the history of the calling repository
  # checked out at +root+ keep on its pin, as inputs/upstreams.yml's
  # reverted list gives one: for the newest release a reverted move took
  # the pin to that is still ahead of the pin; nil when none is.
  def self.hold(root)
    PinHold.holds({}, PinHold.reverts(root, "HEAD"), NAME => load(root).version)[NAME]
  end

  # The commit every line that pins build-tools names.
  def commit = pin.first

  # The release the comment of every line that pins build-tools names, or
  # nil for a pin of no release.
  def version = pin.last

  # What the pin moves to, asking +fetch+ for GitHub's answers, with the
  # releases +held+ that reverted moves hold it back from.
  def find(fetch, held: [])
    commit, current = pin
    check(fetch, commit, current) if current
    versions = releases(fetch)
    beyond, line = versions.partition { |version| current && ToolsPin.line(version) != ToolsPin.line(current) }
    newest = line.max_by { |version| Gem::Version.new(version) }
    beyond = beyond.select { |version| Gem::Version.new(version) > Gem::Version.new(current) }.max_by { |version| Gem::Version.new(version) }
    found = Finding.new(commit:, current:, newer: nil, to: nil, beyond:, held: nil)
    return found if newest.nil? || newest == current || (current && Gem::Version.new(newest) < Gem::Version.new(current))
    return found.with(held: newest) if held.include?(newest)

    to = tag(fetch, newest)
    return found unless current || ahead?(fetch, commit, to)

    found.with(newer: newest, to:)
  end

  # Each workflow's text with the pin moved as +finding+ says: every
  # line that names the pin's commit names the release's, with its
  # version as the line's comment.
  def move(finding)
    texts.transform_values do |text|
      text.lines.map do |line|
        next line unless line.include?(finding.commit)

        "#{line.chomp.sub(finding.commit, finding.to).sub(/ # v\d+\.\d+\.\d+\z/, '')} # v#{finding.newer}\n"
      end.join
    end
  end

  # The commit message of the move +finding+ says: a subject in
  # Conventional Commits' form, a body wrapped at 72, the Pin-moved
  # trailer, for the hold a revert of the commit calls for.
  def self.message(finding)
    body = "The pin watch found the pin of #{REPOSITORY} at #{finding.from}, behind its release " \
      "#{finding.newer}, and moved each workflow's call to the commit of that release's tag. It moves " \
      "before the other pins, so that CI builds each of their moves with that release."
    "chore: move #{REPOSITORY} to #{finding.newer}\n\n#{body.gsub(/(.{1,72})(?:\s+|\z)/, "\\1\n")}\n" \
      "#{PinHold::MOVED}: #{NAME} #{finding.newer}\n"
  end

  # The commit and the release's version of every line that pins
  # build-tools, which have to be one.
  private def pin
    pins = texts.values.flat_map { |text| text.to_enum(:scan, USES).map { Regexp.last_match.values_at(:commit, :version) } }.uniq
    raise Error, "no workflow in #{WORKFLOWS} calls a workflow of #{REPOSITORY}" if pins.empty?
    raise Error, "the workflows in #{WORKFLOWS} name more than one commit of #{REPOSITORY}: #{pins.map(&:compact).map { |each| each.join(' v') }.join(', ')}" unless pins.one?

    pins.first
  end

  # The versions of build-tools' published releases: no draft, no
  # prerelease, and no tag Cutter doesn't give a release.
  private def releases(fetch)
    JSON.parse(fetch.call(RELEASES)).reject { |release| release["draft"] || release["prerelease"] }.filter_map { |release| release.fetch("tag_name")[TAG, "version"] }
  rescue JSON::ParserError => e
    raise Error, "#{RELEASES} answered with no JSON: #{e.message}"
  end

  private def check(fetch, commit, current)
    tagged = tag(fetch, current)
    raise Error, "the pin of #{REPOSITORY} is #{commit}, and its comment names v#{current}, which is #{tagged}" unless tagged == commit
  end

  # The commit of the release +version+'s tag: an annotated tag, as
  # Cutter makes, names a tag object, which names the commit.
  private def tag(fetch, version)
    object = JSON.parse(fetch.call("https://api.github.com/repos/#{REPOSITORY}/git/ref/tags/v#{version}")).fetch("object")
    object = JSON.parse(fetch.call("https://api.github.com/repos/#{REPOSITORY}/git/tags/#{object.fetch('sha')}")).fetch("object") if object.fetch("type") == "tag"
    object.fetch("sha")
  end

  # Whether +to+ comes after +commit+ in build-tools' history, so that a
  # pin of no release never moves back to an older release.
  private def ahead?(fetch, commit, to)
    JSON.parse(fetch.call("https://api.github.com/repos/#{REPOSITORY}/compare/#{commit}...#{to}")).fetch("status") != "behind"
  end

  # How a caller starts the task.
  USAGE = "ruby tasks/tools_pin.rb --caller DIR [--message FILE] [--changelog FILE]"

  # What `ruby tasks/tools_pin.rb` does with its command line +args+:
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

    err.puts "Asking GitHub's API for #{REPOSITORY}' releases"
    finding = load(root).find(fetch, held: PinHold.reverts(root, "HEAD").select { |revert| revert.name == NAME }.map(&:version))
    out.puts report(finding)
    write_move(root, finding, message:, changelog:) if finding.newer
    return 1 if finding.beyond

    finding.newer ? 3 : 0
  rescue Error, PinWatch::Error => e
    err.puts "error    #{NAME}: #{e.message}"
    1
  end

  private_class_method def self.usage(err)
    err.puts USAGE
    1
  end

  # Prints the hold of the pin of the checkout at +root+, if it has one.
  private_class_method def self.held(root, out)
    hold = hold(root) and out.puts PinHold.line(NAME, hold)
    0
  end

  private_class_method def self.report(finding)
    [
      "#{(finding.newer ? 'newer' : 'current').ljust(8)} #{NAME.ljust(18)} #{finding.from}",
      finding.newer && "-> #{finding.newer} (#{finding.to})",
      finding.held && "held back: its move to #{finding.held} was reverted",
      finding.beyond && "(beyond its line: #{finding.beyond}, which a person moves it to)",
    ].compact.join(" ")
  end

  # Writes the move +finding+ says into the checkout at +root+, and its
  # commit message into +message+, a path, and its entry into the
  # changelog +changelog+, a path in the checkout, when they are given.
  private_class_method def self.write_move(root, finding, message:, changelog:)
    load(root).move(finding).each { |path, text| File.write(File.join(root, path), text) }
    File.write(File.join(root, changelog), Changelog.new(changelog).moved(File.read(File.join(root, changelog)), REPOSITORY, finding.from, finding.newer)) if changelog
    File.write(message, message(finding)) if message
  end
end

# ruby tasks/tools_pin.rb --caller DIR [--message FILE] [--changelog FILE]
# finds the pin of outfit-rb/build-tools in the workflows of the calling
# repository checked out at DIR, says what it found, and moves it to the
# newest release of its line, writing the move's commit message into
# FILE with --message, and its entry into the changelog FILE, a path in
# the checkout, with --changelog. It exits 3 when it moved the pin, 0
# when the pin stays, and 1, after any move, when a person is needed: the
# pin could not be read, or build-tools has released beyond its line.
#
# ruby tasks/tools_pin.rb --caller DIR --held prints the pin's hold, if
# it has one, as tasks/pin_hold.rb list prints each hold, and asks
# GitHub nothing.
exit ToolsPin.main(ARGV) if $PROGRAM_NAME == __FILE__
