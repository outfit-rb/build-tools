# frozen_string_literal: true

require "json"
require_relative "test_helper"
require_relative "../tasks/tools_pin"

# A calling repository's pin of outfit-rb/build-tools, and its move to a
# newer release, against GitHub's API as the tests answer for it, in the
# shapes it answered with for v0.1.0 on 2026-12-12.
class ToolsPinTest < Minitest::Test
  API = "https://api.github.com/repos/outfit-rb/build-tools"
  OLD = "c99059d4599758ca79126a5173825b9d34777576"
  V010 = "b12240017330ed7158d4294c1b016301ad03a62a"

  # Serves each URL the body a test gives it.
  class Answers
    def initialize(bodies) = @bodies = bodies
    def call(url) = @bodies.fetch(url) { raise PinWatch::Error, "#{url} answered 404" }
  end

  CI = <<~YAML
    jobs:
      # Each ruby a release publishes.
      rubies:
        uses: outfit-rb/build-tools/.github/workflows/rubies.yml@%<commit>s
        with:
          ref: %<commit>s
          pins: inputs
  YAML

  SNAPSHOT = <<~YAML
    jobs:
      record:
        uses: outfit-rb/build-tools/.github/workflows/snapshot.yml@%<commit>s
        with:
          ref: %<commit>s
  YAML

  def pinned(commit, comment = "")
    { "ci.yml" => format(CI, commit: "#{commit}#{comment}"), "snapshot.yml" => format(SNAPSHOT, commit: "#{commit}#{comment}") }
  end

  def releases(*tags) = JSON.generate(tags.map { |tag| { "tag_name" => tag, "draft" => false, "prerelease" => false } })

  # The answers that resolve the tag of +version+ to +commit+, through an
  # annotated tag, as Cutter tags a release.
  def tag(version, commit)
    object = Digest::SHA1.hexdigest(version)
    {
      "#{API}/git/ref/tags/v#{version}" => JSON.generate("object" => { "type" => "tag", "sha" => object }),
      "#{API}/git/tags/#{object}" => JSON.generate("object" => { "type" => "commit", "sha" => commit }),
    }
  end

  def compare(base, head, status) = { "#{API}/compare/#{base}...#{head}" => JSON.generate("status" => status) }

  def test_a_pin_of_no_release_moves_to_the_newest_release_where_it_is_ahead
    pin = ToolsPin.new(pinned(OLD))
    answers = Answers.new({ ToolsPin::RELEASES => releases("v0.1.0") }.merge(tag("0.1.0", V010), compare(OLD, V010, "ahead")))

    finding = pin.find(answers)
    moved = pin.move(finding)

    assert_equal [OLD, nil, "0.1.0", V010], [finding.commit, finding.current, finding.newer, finding.to]
    assert_equal pinned(V010, " # v0.1.0"), moved
    assert_equal OLD[0, 7], finding.from
  end

  def test_a_pin_of_no_release_ahead_of_every_release_stays
    answers = Answers.new({ ToolsPin::RELEASES => releases("v0.1.0") }.merge(tag("0.1.0", V010), compare(OLD, V010, "behind")))

    assert_nil ToolsPin.new(pinned(OLD)).find(answers).newer
  end

  # Cutter raises a release's middle number for a breaking change before
  # 1.0.0, and its first number from 1.0.0 on, so the pin stays in that
  # line: a breaking release changes what a caller declares, which a
  # person does.
  def test_a_pin_moves_to_the_newest_release_of_its_line_and_tells_of_one_beyond
    newest = "d" * 40
    answers = Answers.new({ ToolsPin::RELEASES => releases("v0.2.0", "v0.1.3", "v0.1.2", "v0.1.0") }
      .merge(tag("0.1.0", V010), tag("0.1.3", newest)))

    finding = ToolsPin.new(pinned(V010, " # v0.1.0")).find(answers)

    assert_equal ["0.1.0", "0.1.3", newest, "0.2.0"], [finding.current, finding.newer, finding.to, finding.beyond]
    assert_equal "0.1.0", finding.from
    assert_equal [[0, 1], [1]], [ToolsPin.line("0.1.3"), ToolsPin.line("1.4.0")]
  end

  def test_a_pin_at_the_newest_release_of_its_line_stays
    answers = Answers.new({ ToolsPin::RELEASES => releases("v0.1.0") }.merge(tag("0.1.0", V010)))

    finding = ToolsPin.new(pinned(V010, " # v0.1.0")).find(answers)

    assert_equal [nil, nil], [finding.newer, finding.beyond]
  end

  # A move of the pin that a person reverted holds it back from that
  # release, until build-tools releases a newer one.
  def test_a_release_whose_move_was_reverted_is_not_taken
    answers = Answers.new({ ToolsPin::RELEASES => releases("v0.1.1", "v0.1.0") }.merge(tag("0.1.0", V010)))

    finding = ToolsPin.new(pinned(V010, " # v0.1.0")).find(answers, held: ["0.1.1"])

    assert_equal [nil, "0.1.1"], [finding.newer, finding.held]
  end

  def test_drafts_prereleases_and_other_tags_are_no_releases_to_move_to
    listed = JSON.generate([
      { "tag_name" => "v0.1.1", "draft" => true, "prerelease" => false },
      { "tag_name" => "v0.1.2", "draft" => false, "prerelease" => true },
      { "tag_name" => "nightly", "draft" => false, "prerelease" => false },
      { "tag_name" => "v0.1.0", "draft" => false, "prerelease" => false },
    ])

    assert_nil ToolsPin.new(pinned(V010, " # v0.1.0")).find(Answers.new({ ToolsPin::RELEASES => listed }.merge(tag("0.1.0", V010)))).newer
  end

  def test_a_pin_that_is_not_one_commit_everywhere_is_for_a_person
    texts = pinned(V010).merge("snapshot.yml" => format(SNAPSHOT, commit: OLD))

    error = assert_raises(ToolsPin::Error) { ToolsPin.new(texts).commit }
    assert_includes error.message, "name more than one commit of outfit-rb/build-tools"
    assert_raises(ToolsPin::Error) { ToolsPin.new("ci.yml" => "jobs: {}\n").commit }
  end

  def test_a_pin_whose_comment_names_a_release_of_another_commit_is_for_a_person
    answers = Answers.new({ ToolsPin::RELEASES => releases("v0.1.0") }.merge(tag("0.1.0", V010)))

    error = assert_raises(ToolsPin::Error) { ToolsPin.new(pinned(OLD, " # v0.1.0")).find(answers) }
    assert_equal "the pin of outfit-rb/build-tools is #{OLD}, and its comment names v0.1.0, which is #{V010}", error.message
  end

  def test_the_moves_message_names_the_release_for_its_revert_s_hold
    answers = Answers.new({ ToolsPin::RELEASES => releases("v0.1.0") }.merge(tag("0.1.0", V010), compare(OLD, V010, "ahead")))
    message = ToolsPin.message(ToolsPin.new(pinned(OLD)).find(answers))

    assert message.start_with?("chore: move outfit-rb/build-tools to 0.1.0\n\n")
    assert_includes message, "\nPin-moved: build-tools 0.1.0\n"
    assert message.lines.all? { |line| line.chomp.size <= 72 }
  end

  def test_load_reads_every_workflow_of_the_checkout
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, ".github/workflows"))
      pinned(V010).each { |name, text| File.write(File.join(root, ".github/workflows", name), text) }

      assert_equal V010, ToolsPin.load(root).commit
      assert_equal %w[.github/workflows/ci.yml .github/workflows/snapshot.yml], ToolsPin.load(root).texts.keys.sort
    end
  end
end
