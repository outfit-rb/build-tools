# frozen_string_literal: true

require "json"
require "open3"
require "stringio"
require_relative "test_helper"
require_relative "../tasks/tools_pin"

# A calling repository's pin of outfit-rb/build-tools, and its move to a
# newer release, against GitHub's API as the tests answer for it, in the
# shapes it answered with for v0.1.0 on 2026-12-12.
class ToolsPinTest < Minitest::Test
  API = "https://api.github.com/repos/outfit-rb/build-tools"
  OLD = "c99059d4599758ca79126a5173825b9d34777576"
  V010 = "b12240017330ed7158d4294c1b016301ad03a62a"
  RUN = "https://github.com/outfit-rb/builds/actions/runs/1"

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
    assert message.end_with?("\n\nPin-moved: build-tools 0.1.0\n"), message
    assert message.lines.all? { |line| line.chomp.size <= 72 }
  end

  # The hold, from a caller's history as the pin watch and Cutter's build
  # cop write it: a move with its Pin-moved trailer, and git's revert of
  # it with the red run's line. It stays while the reverted release is
  # ahead of the pin, and goes once a later move passes it.
  def test_a_reverted_move_holds_the_pin_back_until_a_later_move_passes_its_release
    Dir.mktmpdir do |root|
      git = ["git", "-C", root, "-c", "user.name=Test", "-c", "user.email=test@example.com"]
      workflows = File.join(root, ".github/workflows")
      FileUtils.mkdir_p(workflows)
      commit = lambda do |pin, version, message|
        pinned(pin, " # v#{version}").each { |name, text| File.write(File.join(workflows, name), text) }
        system(*git, "add", ".", exception: true)
        system(*git, "commit", "--quiet", "-m", message, exception: true)
        Open3.capture2(*git, "rev-parse", "HEAD").first.chomp
      end
      system(*git, "init", "--quiet", exception: true)
      commit.(OLD, "0.6.0", "chore: pin")
      assert_nil ToolsPin.hold(root)

      moved = commit.(V010, "0.7.0", "chore: move outfit-rb/build-tools to 0.7.0\n\nPin-moved: build-tools 0.7.0")
      revert = commit.(OLD, "0.6.0", "revert: chore: move outfit-rb/build-tools to 0.7.0\n\nThis reverts commit #{moved}.\n\n" \
        "Failed jobs, in #{RUN}:\n\n- rubies / The release's files\n")
      assert_equal({ "version" => "0.7.0", "run" => RUN, "revert" => revert }, ToolsPin.hold(root))

      commit.("e" * 40, "0.7.1", "chore: move outfit-rb/build-tools to 0.7.1\n\nPin-moved: build-tools 0.7.1")
      assert_nil ToolsPin.hold(root)
    end
  end

  # The command line, run on a calling repository's checkout of its own.
  # +history+ lists commit messages made after the one that pins the
  # workflows; a message with PREVIOUS reverts the commit before it.
  def run_main(*arguments, texts: pinned(OLD), answers: Answers.new({}), history: [])
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, ".github/workflows"))
      texts.each { |name, text| File.write(File.join(root, ".github/workflows", name), text) }
      File.write(File.join(root, "CHANGELOG.md"), "# Changelog\n\n## [Unreleased]\n")
      git = ["git", "-C", root, "-c", "user.name=Test", "-c", "user.email=test@example.com"]
      system(*git, "init", "--quiet", exception: true)
      system(*git, "add", ".", exception: true)
      system(*git, "commit", "--quiet", "-m", "chore: pin", exception: true)
      history.each do |message|
        previous = IO.popen([*git, "rev-parse", "HEAD"], &:read).strip
        system(*git, "commit", "--quiet", "--allow-empty", "-m", message.sub("PREVIOUS", previous), exception: true)
      end
      out = StringIO.new
      err = StringIO.new
      status = ToolsPin.main(arguments.map { |each| (each == :root) ? root : each }, fetch: answers, out:, err:)
      yield(status, out.string, err.string, root) if block_given?
      [status, out.string, err.string]
    end
  end

  def test_the_command_moves_the_pin_and_writes_the_message_and_the_changelog
    answers = Answers.new({ ToolsPin::RELEASES => releases("v0.1.0") }.merge(tag("0.1.0", V010), compare(OLD, V010, "ahead")))
    Dir.mktmpdir do |folder|
      message = File.join(folder, "message.txt")

      run_main("--caller", :root, "--message", message, "--changelog", "CHANGELOG.md", answers:) do |status, out, err, root|
        pinned(V010, " # v0.1.0").each { |name, text| assert_equal text, File.read(File.join(root, ".github/workflows", name)) }
        assert_equal 3, status
        assert_equal "Asking GitHub's API for outfit-rb/build-tools' releases\n", err
        assert_equal "newer    build-tools        #{OLD[0, 7]} -> 0.1.0 (#{V010})\n", out
        assert_includes File.read(File.join(root, "CHANGELOG.md")), "outfit-rb/build-tools 0.1.0, from #{OLD[0, 7]}"
      end
      assert_equal "chore: move outfit-rb/build-tools to 0.1.0", File.read(message).lines.first.chomp
    end
  end

  def test_the_command_leaves_a_pin_at_the_newest_release_of_its_line_and_exits_0
    answers = Answers.new({ ToolsPin::RELEASES => releases("v0.1.0") }.merge(tag("0.1.0", V010)))

    assert_equal [0, "current  build-tools        0.1.0\n"], run_main("--caller", :root, texts: pinned(V010, " # v0.1.0"), answers:).values_at(0, 1)
  end

  def test_the_command_exits_1_for_a_release_beyond_the_pins_line_and_moves_nothing
    answers = Answers.new({ ToolsPin::RELEASES => releases("v0.1.0", "v0.2.0") }.merge(tag("0.1.0", V010)))

    run_main("--caller", :root, texts: pinned(V010, " # v0.1.0"), answers:) do |status, out, _err, root|
      assert_equal 1, status
      assert_includes out, "(beyond its line: 0.2.0, which a person moves it to)"
      assert_equal pinned(V010, " # v0.1.0")["ci.yml"], File.read(File.join(root, ".github/workflows/ci.yml"))
    end
  end

  def test_the_command_says_a_move_that_was_reverted_holds_the_pin_back
    answers = Answers.new({ ToolsPin::RELEASES => releases("v0.1.0") }.merge(tag("0.1.0", V010), compare(OLD, V010, "ahead")))
    history = ["chore: move outfit-rb/build-tools to 0.1.0\n\nPin-moved: build-tools 0.1.0", "Revert it\n\nThis reverts commit PREVIOUS."]

    status, out, = run_main("--caller", :root, answers:, history:)

    assert_equal [0, "current  build-tools        #{OLD[0, 7]} held back: its move to 0.1.0 was reverted\n"], [status, out]
  end

  def test_the_command_says_why_a_pin_could_not_be_read_and_exits_1
    status, out, err = run_main("--caller", :root, texts: { "ci.yml" => "jobs: {}\n" })

    assert_equal [1, ""], [status, out]
    assert_equal "Asking GitHub's API for outfit-rb/build-tools' releases\nerror    build-tools: no workflow in .github/workflows calls a workflow of outfit-rb/build-tools\n", err
  end

  def test_the_command_prints_the_hold_a_revert_keeps_on_the_pin_and_asks_github_nothing
    history = ["chore: move outfit-rb/build-tools to 0.2.0\n\nPin-moved: build-tools 0.2.0", "Revert it\n\nThis reverts commit PREVIOUS."]

    run_main("--caller", :root, "--held", texts: pinned(V010, " # v0.1.0"), history:) do |status, out, err, root|
      assert_equal [0, ""], [status, err]
      assert_match(/\Abuild-tools\t0\.2\.0\t\h{40}\n\z/, out)
      assert_equal pinned(V010, " # v0.1.0")["ci.yml"], File.read(File.join(root, ".github/workflows/ci.yml"))
    end
  end

  def test_the_command_prints_no_hold_for_a_pin_nothing_holds_back
    assert_equal [0, "", ""], run_main("--caller", :root, "--held", texts: pinned(V010, " # v0.1.0"))
  end

  def test_the_command_says_how_it_is_called_without_a_caller
    assert_equal [1, "", "#{ToolsPin::USAGE}\n"], run_main
  end

  def test_a_releases_answer_that_is_no_json_is_an_error
    error = assert_raises(ToolsPin::Error) { ToolsPin.new(pinned(OLD)).find(Answers.new(ToolsPin::RELEASES => "<html>")) }

    assert_match(/\A#{Regexp.escape(ToolsPin::RELEASES)} answered with no JSON: /, error.message)
  end

  # A lightweight tag names the commit itself, where an annotated one
  # names a tag object.
  def test_a_lightweight_tag_names_the_commit
    answers = Answers.new({ ToolsPin::RELEASES => releases("v0.1.0"), "#{API}/git/ref/tags/v0.1.0" => JSON.generate("object" => { "type" => "commit", "sha" => V010 }) }
      .merge(compare(OLD, V010, "ahead")))

    assert_equal V010, ToolsPin.new(pinned(OLD)).find(answers).to
  end

  def test_the_command_moves_the_pin_with_no_message_or_changelog_asked_for
    answers = Answers.new({ ToolsPin::RELEASES => releases("v0.1.0") }.merge(tag("0.1.0", V010), compare(OLD, V010, "ahead")))

    run_main("--caller", :root, answers:) do |status, _out, _err, root|
      assert_equal 3, status
      assert_equal "# Changelog\n\n## [Unreleased]\n", File.read(File.join(root, "CHANGELOG.md"))
    end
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
