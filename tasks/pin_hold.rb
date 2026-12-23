# frozen_string_literal: true

require "json"
require "open3"
require "yaml"
require_relative "caller_workflows"
require_relative "pin_watch"

# Holds a pin back from the release a reverted move took it to.
#
# The pin watch lands each move on trunk with no proof of its own, and
# trunk's next full run of CI proves it. When that run is red because of
# the move, the build cop reverts it, as it reverts any commit. The
# watch would then find the pin behind the same release the next day and
# move it there again, to be reverted again.
#
# This reads trunk's history instead of keeping a record of its own:
# each revert (git's "This reverts commit SHA") of a commit whose
# Pin-moved trailer names an upstream and a release (tasks/pin_move.rb),
# with the red run that Cutter's build cop links in its revert. It
# holds each upstream back from the newest such release still ahead of
# its pin, in inputs/upstreams.yml's reverted list, and drops a hold
# once the pin has reached or passed its release, as a move to a newer
# one does.
#
# A calling repository's history also records what each move of Ruby was
# built with: its pin of build-tools and its submodule of patches. A
# release of Ruby is held only while both are still those, since a
# refreshed series or a newer build-tools may build it.
#
#   holds = PinHold.read(".")                  # what the history calls for
#   text = PinHold.render(text, holds)         # inputs/upstreams.yml with them
class PinHold
  # The trailer of a move's commit that names the upstream and the
  # release it moved to.
  MOVED = "Pin-moved"

  # The upstream of Ruby's releases.
  RUBY = "ruby"

  # The line of Cutter's build cop's revert that links the red run, after
  # its failed jobs, or when CI never started there (Cutter's
  # lib/cutter/build_cop/revert_message.rb, at the commit ci.yml pins).
  RED_RUN = %r{^(?:Failed jobs|CI never started), in (\S+/actions/runs/\d+)[:.]$}

  # What git revert writes into a revert's message.
  REVERTS = /^This reverts commit (\h{40})\b/

  # The list in inputs/upstreams.yml that holds them, which is last in
  # the file so that it can be written whole.
  LIST = /^reverted:.*\z/m

  # One reverted move: the upstream, the release it moved to, the red
  # run that the revert names, the revert, and the move it reverts.
  class Revert < Data.define(:name, :version, :run, :revert, :moved)
    # The hold, as inputs/upstreams.yml's reverted list gives it.
    def to_h
      { "version" => version, "run" => run, "revert" => revert }.compact
    end
  end

  # The holds that the history of +ref+ in the git checkout at +root+
  # calls for, by upstream, given the checkout's pins and its holds: in
  # outfit-rb/build-tools' own checkout, those its list gives; in a
  # calling repository's, whose upstreams the checkout of build-tools at
  # +tools+ lists, none, since that list holds build-tools' own.
  def self.read(root, ref = "HEAD", tools: root)
    watch = PinWatch.load(root, tools:)
    current = watch.upstreams.to_h { |upstream| [upstream.name, watch.current(upstream)] }
    held = PinWatch.own?(root, tools) ? watch.upstreams.select(&:reverted).to_h { |upstream| [upstream.name, upstream.reverted] } : {}
    holds(held, standing(root, ref, reverts(root, ref)), current)
  end

  # Each hold of +held+, and of +reverts+, that is for a release newer
  # than the pin +current+ names for its upstream; for an upstream with
  # several, the newest.
  def self.holds(held, reverts, current)
    candidates = held.map { |name, hold| [name, hold] } + reverts.map { |revert| [revert.name, revert.to_h] }
    candidates.each_with_object({}) do |(name, hold), holds|
      next unless current.key?(name) && newer?(hold.fetch("version"), current.fetch(name))
      next if holds[name] && !newer?(hold.fetch("version"), holds[name].fetch("version"))

      holds[name] = hold
    end
  end

  # The moves reverted on the history of +ref+, newest first.
  def self.reverts(root, ref)
    revert = git(root, "log", "--format=%H%x1f%B%x1e", "--grep=^This reverts commit ", ref)
    found = revert.split("\x1e").map(&:strip).reject(&:empty?).filter_map do |record|
      sha, body = record.split("\x1f", 2)
      reverted = body[REVERTS, 1] and [reverted, sha, body[RED_RUN, 1]]
    end
    return [] if found.empty?

    moved = git(root, "log", "--no-walk=unsorted", "--format=%H%x1f%(trailers:key=#{MOVED},valueonly,separator=%x2c)%x1e", *found.map(&:first))
    moves = moved.split("\x1e").map(&:strip).reject(&:empty?).to_h { |record| record.split("\x1f", 2).map(&:strip) }
    found.filter_map do |reverted, sha, run|
      name, version = moves[reverted].to_s.split(" ", 2)
      Revert.new(name:, version:, run:, revert: sha, moved: reverted) if version
    end
  end

  # +text+, inputs/upstreams.yml, with its reverted list +holds+.
  def self.render(text, holds)
    raise PinWatch::Error, "inputs/upstreams.yml ends with no reverted list" unless text.match?(LIST)

    list = holds.sort.map { |name, hold| "  #{name}: {#{hold.map { |key, value| "#{key}: #{JSON.generate(value.to_s)}" }.join(', ')}}\n" }
    text.sub(LIST, list.empty? ? "reverted: {}\n" : "reverted:\n#{list.join}")
  end

  # The line that gives the hold +hold+ of the pin +name+: the name, the
  # release, and the red run or else the revert, separated by tabs, as
  # each task that lists holds prints it for .github/scripts/pin-watch.sh.
  def self.line(name, hold)
    [name, hold.fetch("version"), hold["run"] || hold["revert"]].join("\t")
  end

  # The holds inputs/upstreams.yml's +text+ gives, by upstream.
  def self.listed(text)
    YAML.safe_load(text).fetch("reverted") || {}
  end

  # What `ruby tasks/pin_hold.rb` does with its command line +args+, for the
  # checkout of build-tools at +tools+, whose inputs/upstreams.yml it
  # rewrites: the holds it prints to +out+, and, unless +args+ starts with
  # list, writes into that file.
  def self.main(args, tools:, out: $stdout)
    args = args.dup
    root = (index = args.index("--caller")) ? File.expand_path(args.slice!(index, 2).last) : tools
    path = File.join(tools, "inputs/upstreams.yml")
    listing = args.first == "list"
    holds = listing ? listed(File.read(path)) : read(root, tools:)
    File.write(path, render(File.read(path), holds)) unless listing
    holds.sort.each { |name, hold| out.puts line(name, hold) }
  end

  # +reverts+ without those of a move of Ruby built with a pin of
  # build-tools or patches other than +ref+'s. They are the move commit's,
  # which CI built, since the revert's may hold a later move of either.
  private_class_method def self.standing(root, ref, reverts)
    now = nil
    reverts.reject do |revert|
      revert.name == RUBY && CallerWorkflows.build(root, revert.moved) != (now ||= CallerWorkflows.build(root, ref))
    end
  end

  private_class_method def self.newer?(version, than)
    Gem::Version.new(version.to_s.tr("-", ".")) > Gem::Version.new(than.to_s.tr("-", "."))
  rescue ArgumentError
    false
  end

  private_class_method def self.git(root, *args)
    out, err, status = Open3.capture3("git", *args, chdir: root)
    raise PinWatch::Error, "git #{args.first} failed: #{err}" unless status.success?

    out
  end
end

# ruby tasks/pin_hold.rb [list] [--caller DIR]
# rewrites inputs/upstreams.yml's reverted list from trunk's history at
# HEAD, and prints each hold; with list, prints the holds the file gives
# and changes nothing. Each line is NAME, VERSION, and the red run or the
# revert, separated by tabs. With --caller DIR, the history and the pins
# are those of the calling repository checked out at DIR, and the list
# this checkout of outfit-rb/build-tools holds for the run is that
# repository's.
PinHold.main(ARGV, tools: File.expand_path("..", __dir__)) if $PROGRAM_NAME == __FILE__
