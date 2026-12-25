# frozen_string_literal: true

require "fileutils"
require "stringio"
require "tmpdir"
require_relative "test_helper"
require_relative "support/task_script"
require_relative "../tasks/ruby_watch"

# The watch that starts a calling repository's pin watch soon after Ruby
# publishes a release newer than the caller's pin.
class RubyWatchTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  NOW = Time.utc(2026, 12, 22, 12)
  # No release of Ruby's, so that a move of the repository's pin of Ruby
  # leaves this test as it is.
  PINNED = "9.1.0"

  # Stands in for PinWatch::Fetch, with Ruby's list of its releases, or
  # the error reading it raises, and a server that serves their tarballs
  # when +served+.
  class List
    attr_reader :asked

    def initialize(answer, served: true)
      @answer = answer
      @served = served
      @asked = []
    end

    def call(url)
      @asked << url
      raise @answer if @answer.is_a?(Exception)

      @answer
    end

    def serves?(_url) = @served
  end

  # Stands in for GitHubAPI, with the runs of the caller's pin watch.
  class Repository
    attr_reader :asked, :posted

    def initialize(runs)
      @runs = runs
      @asked = []
      @posted = []
    end

    def get(path, **query)
      @asked << [path, query]
      raise @runs if @runs.is_a?(Exception)

      { "workflow_runs" => @runs }
    end

    def post(path, **fields)
      @posted << [path, fields]
    end
  end

  def setup
    @root = Dir.mktmpdir("ruby-watch")
    git("init", "--quiet")
    commit("chore: pin Ruby", pins(PINNED))
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def test_a_release_newer_than_the_pin_starts_the_pin_watch_on_trunk_with_its_push
    status = watch(releases: ["9.1.0", "9.1.1"])

    assert_equal 0, status
    assert_equal [["actions/workflows/pins.yml/dispatches", { ref: "trunk", inputs: { push: "true" } }]], @github.posted
    assert_includes @out.string, "9.1.0 -> 9.1.1"
    assert_includes @out.string, "Started pins.yml on trunk."
  end

  def test_a_release_whose_tarball_cannot_be_downloaded_yet_starts_nothing_and_fails_nothing
    status = watch(releases: ["9.1.0", "9.1.1"], served: false)

    assert_equal [0, [], []], [status, @github.asked, @github.posted]
    assert_includes @out.string, "held back from 9.1.1: it is on its way"
  end

  def test_a_pin_at_the_newest_release_asks_github_nothing
    status = watch(releases: ["9.0.9", "9.1.0"])

    assert_equal [0, [], []], [status, @github.asked, @github.posted]
    assert_includes @out.string, "current"
  end

  def test_a_run_of_the_pin_watch_under_way_is_left_to_move_the_pin
    %w[queued in_progress waiting pending].each do |state|
      watch(releases: ["9.1.1"], runs: [run_of("schedule", "Kerrick-AI", state, hours_ago: 5)])

      assert_empty @github.posted, state
      assert_includes @out.string, "A run of pins.yml is under way, or this watch started one less than 3 hours ago."
    end
  end

  def test_a_run_this_watch_started_less_than_3_hours_ago_is_not_repeated
    watch(releases: ["9.1.1"], runs: [run_of("workflow_dispatch", "github-actions[bot]", "completed", hours_ago: 2.9)])

    assert_empty @github.posted
  end

  def test_a_move_this_watch_started_3_hours_ago_is_tried_again
    watch(releases: ["9.1.1"], runs: [run_of("workflow_dispatch", "github-actions[bot]", "completed", hours_ago: 3)])

    refute_empty @github.posted
  end

  # A run that the schedule or a person started may have read Ruby's
  # releases before this one was among them.
  def test_a_finished_run_that_this_watch_did_not_start_does_not_count
    scheduled = run_of("schedule", "Kerrick-AI", "completed", hours_ago: 0.1)
    by_a_person = run_of("workflow_dispatch", "Kerrick", "completed", hours_ago: 0.1)

    watch(releases: ["9.1.1"], runs: [scheduled, by_a_person])

    refute_empty @github.posted
  end

  def test_the_runs_asked_for_are_those_of_the_pin_watch_the_caller_names
    watch(releases: ["9.1.1"], args: ["--pin-watch", "moves.yml"])

    assert_equal [["actions/workflows/moves.yml/runs", { per_page: 30 }]], @github.asked
    assert_equal "actions/workflows/moves.yml/dispatches", @github.posted.first.first
  end

  def test_a_release_whose_move_was_reverted_starts_nothing
    commit("chore: move Ruby to 9.1.1\n\nPin-moved: ruby 9.1.1", pins("9.1.1"))
    moved = head
    commit("Revert \"chore: move Ruby to 9.1.1\"\n\nThis reverts commit #{moved}.", pins(PINNED))

    watch(releases: ["9.1.1"])

    assert_empty @github.posted
    assert_includes @out.string, "held back: its move to that release was reverted"
  end

  def test_a_reverted_release_starts_the_pin_watch_once_the_pin_of_build_tools_has_moved
    commit("chore: move Ruby to 9.1.1\n\nPin-moved: ruby 9.1.1", pins("9.1.1"))
    moved = head
    commit("Revert \"chore: move Ruby to 9.1.1\"\n\nThis reverts commit #{moved}.", pins(PINNED))
    FileUtils.mkdir_p(File.join(@root, ".github/workflows"))
    File.write(File.join(@root, ".github/workflows/pins.yml"), "jobs:\n  pins:\n    uses: outfit-rb/build-tools/.github/workflows/pins.yml@#{'2' * 40}\n")
    commit("chore: move outfit-rb/build-tools", pins(PINNED))

    watch(releases: ["9.1.1"])

    refute_empty @github.posted
  end

  def test_a_release_after_a_reverted_one_starts_the_pin_watch
    commit("chore: move Ruby to 9.1.1\n\nPin-moved: ruby 9.1.1", pins("9.1.1"))
    moved = head
    commit("Revert \"chore: move Ruby to 9.1.1\"\n\nThis reverts commit #{moved}.", pins(PINNED))

    watch(releases: ["9.1.1", "9.1.2"])

    refute_empty @github.posted
  end

  def test_ruby_releases_that_cannot_be_read_fail_the_watch
    status = watch(releases: PinWatch::Error.new("the list answered 503"))

    assert_equal [1, []], [status, @github.posted]
    assert_includes @err.string, "::error::the list answered 503"
    assert_empty @out.string
  end

  def test_a_list_of_no_release_fails_the_watch
    status = watch(releases: [])

    assert_equal 1, status
    assert_includes @err.string, "lists no version"
  end

  def test_an_answer_of_githubs_that_is_no_success_fails_the_watch
    status = watch(releases: ["9.1.1"], runs: GitHubAPI::Error.new("GitHub's API answered 404"))

    assert_equal [1, []], [status, @github.posted]
    assert_includes @err.string, "::error::GitHub's API answered 404"
  end

  def test_pins_with_no_ruby_fail_the_watch
    commit("chore: drop the pin", "rust:\n  version: 1.0.0\n")

    status = watch(releases: ["9.1.1"])

    assert_equal 1, status
    assert_includes @err.string, "::error::inputs/sources.yml pins no Ruby"
  end

  def test_each_request_is_announced_before_it_is_made
    watch(releases: ["9.1.1"])

    assert_equal [
      "Asking https://raw.githubusercontent.com/ruby/www.ruby-lang.org/master/_data/releases.yml for Ruby's releases",
      "Asking GitHub for the newest runs of pins.yml",
      "Asking GitHub to start pins.yml on trunk",
    ], @err.string.lines(chomp: true)
  end

  def test_the_command_takes_the_token_on_standard_input
    made = []
    github = -> (**arguments) { Repository.new([]).tap { made << arguments } }

    status = RubyWatch.main(["--caller", @root], stdin: StringIO.new("a-token\n"), env: { "GITHUB_REPOSITORY" => "outfit-rb/builds" },
      fetch: List.new(list(["9.1.0"])), tools: ROOT, github:, out: StringIO.new, err: StringIO.new)

    assert_equal 0, status
    assert_equal [{ repository: "outfit-rb/builds", token: "a-token" }], made
  end

  def test_the_command_needs_a_token
    out, err, status = TaskScript.run("ruby_watch.rb", "--caller", @root)

    assert_equal [1, ""], [status.exitstatus, out]
    assert_equal "ruby tasks/ruby_watch.rb: no GitHub token on standard input\n", err
  end

  def test_the_command_needs_the_callers_checkout
    out, err, status = TaskScript.run("ruby_watch.rb")

    assert_equal [1, ""], [status.exitstatus, out]
    assert_equal "usage: ruby tasks/ruby_watch.rb --caller DIR [--pin-watch FILE] < TOKEN\n", err
  end

  private def watch(releases:, runs: [], args: [], served: true)
    answer = releases.is_a?(Exception) ? releases : list(releases)
    @github = Repository.new(runs)
    @out = StringIO.new
    @err = StringIO.new
    RubyWatch.main(["--caller", @root, *args], stdin: StringIO.new("a-token"), env: { "GITHUB_REPOSITORY" => "outfit-rb/builds" },
      fetch: List.new(answer, served:), tools: ROOT, github: -> (**) { @github }, out: @out, err: @err, now: NOW)
  end

  private def list(versions)
    YAML.dump(versions.map { |version| { "version" => version, "url" => { "gz" => "https://cache.ruby-lang.org/pub/ruby/ruby-#{version}.tar.gz" } } })
  end

  private def run_of(event, actor, status, hours_ago:)
    { "event" => event, "actor" => { "login" => actor }, "status" => status, "created_at" => (NOW - (hours_ago * 3600)).iso8601 }
  end

  private def pins(version)
    "ruby:\n  version: #{version}\n  url: https://cache.ruby-lang.org/pub/ruby/ruby-#{version}.tar.gz\n"
  end

  private def commit(message, sources)
    FileUtils.mkdir_p(File.join(@root, "inputs"))
    File.write(File.join(@root, "inputs/sources.yml"), sources)
    git("add", ".")
    git("commit", "--quiet", "-m", message)
  end

  private def head = Open3.capture2("git", "-C", @root, "rev-parse", "HEAD").first.chomp

  private def git(*)
    system("git", "-C", @root, "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "-c", "core.autocrlf=false", *, exception: true)
  end
end
