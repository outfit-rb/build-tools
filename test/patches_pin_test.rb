# frozen_string_literal: true

require "json"
require "open3"
require_relative "test_helper"
require_relative "../tasks/patches_pin"

# A calling repository's submodule of outfit-rb/patches, and its move to
# the newest commit of patches' trunk whose CI passed, against GitHub's
# API as the tests answer for it, in the shapes it answered with on
# 2026-12-12.
class PatchesPinTest < Minitest::Test
  OLD = "57ea2bb5902add4115bc96c8d2c6598f727ef104"
  GREEN = "6a0fd465907493e4fa5299ff8ebe1e7ca1cd889d"
  RED = "f" * 40
  RUN = "https://github.com/outfit-rb/builds/actions/runs/1"

  # Serves each URL the body a test gives it.
  class Answers
    def initialize(bodies) = @bodies = bodies
    def call(url) = @bodies.fetch(url) { raise PinWatch::Error, "#{url} answered 404" }
  end

  CI = <<~YAML
    on:
      push:
        branches: [trunk]
    jobs:
      version:
        uses: setdef/Cutter/.github/workflows/version.yml@#{'c' * 40} # v0.10.5
      rubies:
        uses: outfit-rb/build-tools/.github/workflows/rubies.yml@#{'a' * 40} # v0.3.0
        with:
          ref: #{'a' * 40} # v0.3.0
          pins: inputs
          %<patches>s
  YAML

  def ci(patches = "patches: patches") = format(CI, patches:)

  # Trunk's newest commits, newest first, and the commits whose CI passed.
  def answers(trunk, passed)
    Answers.new(
      PatchesPin::TRUNK => JSON.generate(trunk.map { |sha| { "sha" => sha } }),
      PatchesPin::PASSED => JSON.generate("total_count" => passed.size, "workflow_runs" => passed.map { |sha| { "head_sha" => sha, "conclusion" => "success" } }),
    )
  end

  def test_the_submodule_moves_to_the_newest_commit_of_trunk_whose_ci_passed
    finding = PatchesPin.new("patches", OLD).find(answers([RED, GREEN, OLD], [GREEN, OLD]))

    assert_equal ["patches", OLD, GREEN], [finding.path, finding.commit, finding.to]
    assert_equal OLD[0, 7], finding.from
  end

  # A run that ends with commits whose CI hasn't passed yet, or failed,
  # takes the newest commit before them that passed: it holds every
  # change before it.
  def test_a_tip_whose_ci_has_not_passed_is_not_taken
    finding = PatchesPin.new("patches", GREEN).find(answers([RED, GREEN, OLD], [GREEN, OLD]))

    assert_nil finding.to
  end

  def test_a_submodule_ahead_of_every_commit_that_passed_stays
    finding = PatchesPin.new("patches", RED).find(answers([RED, GREEN], [GREEN]))

    assert_nil finding.to
  end

  def test_a_submodule_older_than_trunk_s_newest_commits_moves
    finding = PatchesPin.new("patches", OLD).find(answers([RED, GREEN], [GREEN]))

    assert_equal GREEN, finding.to
  end

  def test_trunk_with_no_commit_whose_ci_passed_is_for_a_person
    error = assert_raises(PatchesPin::Error) { PatchesPin.new("patches", OLD).find(answers([RED], [])) }

    assert_equal "none of the 1 newest commits of outfit-rb/patches' trunk passed its CI (.github/workflows/ci.yml)", error.message
  end

  # A move that a person reverted holds the submodule back from that
  # commit, until a newer commit of patches' trunk passes its CI.
  def test_a_commit_whose_move_was_reverted_is_not_taken
    finding = PatchesPin.new("patches", OLD).find(answers([GREEN, OLD], [GREEN, OLD]), held: [GREEN])

    assert_equal [nil, GREEN], [finding.to, finding.held]
  end

  def test_an_answer_that_is_no_json_or_a_move_git_refuses_is_for_a_person
    answers = Answers.new(PatchesPin::TRUNK => "<html>")

    assert_includes assert_raises(PatchesPin::Error) { PatchesPin.new("patches", OLD).find(answers) }.message, "answered with no JSON"
    Dir.mktmpdir do |root|
      system("git", "-C", root, "init", "--quiet", exception: true)
      finding = PatchesPin::Finding.new(path: "../patches", commit: OLD, to: GREEN, held: nil)
      assert_includes assert_raises(PatchesPin::Error) { PatchesPin.new("patches", OLD).move(root, finding) }.message, "git update-index failed"
    end
  end

  def test_the_moves_message_names_the_commit_for_its_revert_s_hold
    finding = PatchesPin::Finding.new(path: "patches", commit: OLD, to: GREEN, held: nil)
    message = PatchesPin.message(finding)

    assert message.start_with?("chore: move outfit-rb/patches to 6a0fd46\n\n")
    assert message.end_with?("\n\nPin-moved: patches #{GREEN}\n"), message
    assert message.lines.all? { |line| line.chomp.size <= 72 }
  end

  def test_declared_reads_the_submodule_each_call_of_rubies_yml_names
    assert_equal ["patches"], PatchesPin.declared("ci.yml" => ci, "pins.yml" => "jobs: {}\n")
    assert_empty PatchesPin.declared("ci.yml" => ci(""))
    assert_empty PatchesPin.declared("ci.yml" => ci("patches: \"\""))
  end

  def test_a_submodule_declared_two_ways_or_outside_the_caller_is_for_a_person
    error = assert_raises(PatchesPin::Error) { PatchesPin.declared("ci.yml" => ci, "other.yml" => ci("patches: vendor/patches")) }
    assert_equal "the calls of rubies.yml in .github/workflows name more than one submodule of outfit-rb/patches: patches, vendor/patches", error.message

    ["/patches", "../patches", "a/../../patches", "patches\\x"].each do |path|
      error = assert_raises(PatchesPin::Error) { PatchesPin.declared("ci.yml" => ci("patches: #{JSON.generate(path)}")) }
      assert_equal "#{path} is not a path inside the calling repository", error.message
    end
  end

  def test_load_reads_the_submodule_s_commit_and_move_writes_the_new_one
    Dir.mktmpdir do |root|
      git = ["git", "-C", root, "-c", "user.name=Test", "-c", "user.email=test@example.com"]
      # A checkout that holds no submodule's files has its folder, empty.
      FileUtils.mkdir_p([File.join(root, ".github/workflows"), File.join(root, "patches")])
      File.write(File.join(root, ".github/workflows/ci.yml"), ci)
      system(*git, "init", "--quiet", exception: true)
      system(*git, "update-index", "--add", "--cacheinfo", "160000,#{OLD},patches", exception: true)
      system(*git, "add", ".", exception: true)
      system(*git, "commit", "--quiet", "-m", "chore: pin", exception: true)

      pin = PatchesPin.load(root)
      assert_equal ["patches", OLD], [pin.path, pin.commit]

      pin.move(root, PatchesPin::Finding.new(path: "patches", commit: OLD, to: GREEN, held: nil))
      staged, = Open3.capture2(*git, "ls-files", "--stage", "patches")
      assert_equal "160000 #{GREEN} 0\tpatches\n", staged
    end
  end

  # Commits of outfit-rb/patches have no order to compare without its
  # history, so the hold stays while the submodule pins what the revert
  # left it at, and goes once a later move changes it.
  def test_a_reverted_move_holds_the_submodule_back_until_a_later_move
    Dir.mktmpdir do |root|
      git = ["git", "-C", root, "-c", "user.name=Test", "-c", "user.email=test@example.com"]
      FileUtils.mkdir_p([File.join(root, ".github/workflows"), File.join(root, "patches")])
      File.write(File.join(root, ".github/workflows/ci.yml"), ci)
      commit = lambda do |pin, message|
        system(*git, "update-index", "--add", "--cacheinfo", "160000,#{pin},patches", exception: true)
        system(*git, "add", ".", exception: true)
        system(*git, "commit", "--quiet", "-m", message, exception: true)
        Open3.capture2(*git, "rev-parse", "HEAD").first.chomp
      end
      system(*git, "init", "--quiet", exception: true)
      commit.(OLD, "chore: pin")
      assert_nil PatchesPin.hold(root)

      moved = commit.(RED, "chore: move outfit-rb/patches to fffffff\n\nPin-moved: patches #{RED}")
      revert = commit.(OLD, "revert: chore: move outfit-rb/patches to fffffff\n\nThis reverts commit #{moved}.\n\n" \
        "Failed jobs, in #{RUN}:\n\n- rubies / Build x86_64-linux\n")
      assert_equal({ "version" => RED, "run" => RUN, "revert" => revert }, PatchesPin.hold(root))

      commit.(GREEN, "chore: move outfit-rb/patches to 6a0fd46\n\nPin-moved: patches #{GREEN}")
      assert_nil PatchesPin.hold(root)
    end
  end

  def test_load_finds_nothing_to_move_for_a_caller_that_declares_no_submodule
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, ".github/workflows"))
      File.write(File.join(root, ".github/workflows/ci.yml"), ci(""))

      assert_nil PatchesPin.load(root)
      assert_nil PatchesPin.hold(root)
    end
  end

  def test_load_refuses_a_declared_path_that_is_no_submodule
    Dir.mktmpdir do |root|
      git = ["git", "-C", root, "-c", "user.name=Test", "-c", "user.email=test@example.com"]
      FileUtils.mkdir_p(File.join(root, ".github/workflows"))
      FileUtils.mkdir_p(File.join(root, "patches"))
      File.write(File.join(root, "patches/series.yml"), "{}\n")
      File.write(File.join(root, ".github/workflows/ci.yml"), ci)
      system(*git, "init", "--quiet", exception: true)
      system(*git, "add", ".", exception: true)
      system(*git, "commit", "--quiet", "-m", "chore: pin", exception: true)

      error = assert_raises(PatchesPin::Error) { PatchesPin.load(root) }
      assert_equal "the calling repository's patches, which rubies.yml takes as its submodule of outfit-rb/patches, is not a submodule", error.message
    end
  end
end
