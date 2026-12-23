# frozen_string_literal: true

require "yaml"

# The workflows of a calling repository: the commits of
# outfit-rb/build-tools they pin, and the submodule of outfit-rb/patches
# their calls of rubies.yml give as patches.
#
#   workflows = CallerWorkflows.in(".caller")
#   workflows.pins            # => [["0123...", "0.22.14"]]
#   workflows.patches_paths   # => ["patches"]
class CallerWorkflows
  # The repository the callers pin.
  REPOSITORY = "outfit-rb/build-tools"

  # Where a caller keeps its workflows.
  DIRECTORY = ".github/workflows"

  # A line that pins build-tools: a call of one of its workflows, with
  # the commit, and the version a move writes beside it.
  USES = %r{^\s*uses: #{Regexp.escape(REPOSITORY)}/\.github/workflows/[\w.-]+@(?<commit>\h{40})(?: # v(?<version>\d+\.\d+\.\d+))?\s*$}

  # The workflow a call of which gives the submodule as its patches.
  RUBIES = %r{\A#{Regexp.escape(REPOSITORY)}/\.github/workflows/rubies\.yml@}

  # Each workflow's text, by its path.
  attr_reader :texts

  # The workflows of the checkout at +root+.
  def self.in(root)
    paths = Dir.glob(File.join(root, DIRECTORY, "*.{yml,yaml}"))
    new(paths.to_h { |path| [path.delete_prefix("#{root}/"), File.read(path)] })
  end

  # The workflows in +texts+, each one's text by its path.
  def initialize(texts)
    @texts = texts
  end

  # The commit and release's version of each line that pins build-tools,
  # each pair once.
  def pins
    texts.values.flat_map { |text| text.to_enum(:scan, USES).map { Regexp.last_match.values_at(:commit, :version) } }.uniq
  end

  # The paths the calls of rubies.yml give as their patches input, each
  # once, in order.
  def patches_paths
    texts.values.flat_map do |text|
      (YAML.safe_load(text, aliases: true)&.fetch("jobs", nil) || {}).values.filter_map do |job|
        job.fetch("with", {})["patches"].to_s if job["uses"].to_s.match?(RUBIES)
      end
    end.reject(&:empty?).uniq.sort
  end
end
