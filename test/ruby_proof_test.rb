# frozen_string_literal: true

require "fileutils"
require "stringio"
require "tmpdir"
require_relative "test_helper"
require_relative "support/ruby_reach"
require_relative "support/task_script"
require_relative "../tasks/ruby_proof"

# ci.yml builds no ruby for a commit whose files, apart from those that
# reach no ruby, are those of a commit whose rubies passed.
class RubyProofTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  # Stands in for GitHubAPI, with the commits of the successful runs and
  # the tag of the newest release.
  class Repository
    attr_reader :asked

    def initialize(commits, tag)
      @commits = commits
      @tag = tag
      @asked = []
    end

    def get(path, **query)
      @asked << [path, query]
      return { "tag_name" => @tag } if path == "releases/latest"

      { "workflow_runs" => @commits.map { |commit| { "head_sha" => commit } } }
    end
  end

  def setup
    @root = Dir.mktmpdir("ruby-proof")
    git("init", "--quiet")
    @passed = commit("tasks/ruby_builder.rb" => "builds\n", "docs/rubies.md" => "a page\n", ".github/workflows/ci.yml" => "builds rubies\n")
    git("tag", "v0.1.0")
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def test_a_commit_whose_run_passed_is_proven
    assert proven?(passed: [@passed])
  end

  def test_a_change_to_files_that_reach_no_ruby_is_proven
    commit("docs/rubies.md" => "a better page\n", "CHANGELOG.md" => "an entry\n", "test/ruby_builder_test.rb" => "a test\n")

    assert proven?(passed: [@passed])
  end

  def test_a_change_to_the_build_is_not_proven
    commit("tasks/ruby_builder.rb" => "builds otherwise\n")

    refute proven?(passed: [@passed])
    assert_includes @err.string, "No commit whose rubies passed has these files"
  end

  # The run of the push that changed the build was replaced by the run of
  # the next push, whose own change reaches no ruby.
  def test_a_change_to_the_build_that_a_later_commit_buries_is_not_proven
    commit("tasks/ruby_builder.rb" => "builds otherwise\n")
    commit("docs/rubies.md" => "a better page\n")

    refute proven?(passed: [@passed])
  end

  def test_a_revert_to_the_files_of_an_older_run_that_passed_is_proven
    newer = commit("tasks/ruby_builder.rb" => "builds otherwise\n")
    commit("tasks/ruby_builder.rb" => "builds\n")

    assert proven?(passed: [newer, @passed])
    refute proven?(passed: [newer])
  end

  def test_a_file_that_no_pattern_knows_is_not_proven
    commit("brand/new" => "what it reaches is unknown\n")

    refute proven?(passed: [@passed])
  end

  # A notice's text ships in every ruby, though its name ends as a page's.
  def test_a_markdown_file_below_the_root_is_not_proven
    commit("inputs/notices/prism/LICENSE.md" => "a license\n")

    refute proven?(passed: [@passed])
  end

  def test_a_move_of_the_patches_submodule_is_not_proven
    submodule = -> (sha) { git("update-index", "--add", "--cacheinfo", "160000,#{sha * 40},patches") }
    submodule.call("a")
    git("commit", "--quiet", "-m", "chore: add patches")
    before = head
    submodule.call("b")
    git("commit", "--quiet", "-m", "chore: move patches")

    refute proven?(passed: [before])
  end

  def test_the_newest_release_proves_the_commit_that_records_it
    commit("CHANGELOG.md" => "## [0.1.0]\n")

    assert proven?(tag: "v0.1.0")
  end

  def test_a_commit_the_checkout_lacks_proves_nothing_and_git_says_why
    refute proven?(passed: ["f" * 40], tag: "v9.9.9")
    assert_includes @err.string, "fatal: "
  end

  def test_only_successful_runs_on_trunk_are_asked_for
    proven?(passed: [@passed])

    assert_equal [["actions/workflows/ci.yml/runs", { branch: "trunk", status: "success", per_page: 50 }], ["releases/latest", {}]], @github.asked
  end

  def test_the_command_writes_a_line_of_github_output
    made = []
    github = -> (**arguments) { Repository.new([@passed], "v9.9.9").tap { made << arguments } }
    out = StringIO.new

    status = RubyProof.main(stdin: StringIO.new("a-token\n"), env: { "GITHUB_REPOSITORY" => "outfit-rb/build-tools" }, out:, err: StringIO.new, root: @root, github:)

    assert_equal [0, "proven=true\n"], [status, out.string]
    assert_equal [{ repository: "outfit-rb/build-tools", token: "a-token" }], made
  end

  def test_the_command_needs_a_token
    out, err, status = TaskScript.run("ruby_proof.rb")

    assert_equal [1, ""], [status.exitstatus, out]
    assert_equal "ruby tasks/ruby_proof.rb: no GitHub token on standard input\n", err
  end

  def test_nothing_rubies_yml_runs_is_left_out
    assert_empty(RubyReach.new(ROOT).files.select { |file| left_out?(file) })
  end

  def test_what_decides_the_proof_is_not_left_out
    assert_empty(%w[.github/workflows/ci.yml .github/workflows/rubies.yml tasks/ruby_proof.rb tasks/github_api.rb].select { |file| left_out?(file) })
  end

  def test_each_pattern_left_out_matches_a_file
    tracked = RubyReach.tracked(ROOT)

    assert_empty(RubyProof::LEFT_OUT.reject { |pattern| tracked.any? { |file| matches?(pattern, file) } })
  end

  private def left_out?(file) = RubyProof::LEFT_OUT.any? { |pattern| matches?(pattern, file) }

  # As git matches a glob pathspec: * stops at a slash, and a leading dot
  # is a character like any other.
  private def matches?(pattern, file)
    File.fnmatch?(pattern.sub(%r{/\*\*\z}, "/**/*"), file, File::FNM_PATHNAME | File::FNM_DOTMATCH)
  end

  private def proven?(passed: [], tag: "v9.9.9")
    @github = Repository.new(passed, tag)
    @err = StringIO.new
    RubyProof.new(github: @github, root: @root, err: @err).proven?
  end

  private def commit(files)
    files.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(@root, path)))
      File.write(File.join(@root, path), text)
    end
    git("add", ".")
    git("commit", "--quiet", "-m", "chore: change files")
    head
  end

  private def head = Open3.capture2("git", "-C", @root, "rev-parse", "HEAD").first.chomp

  private def git(*)
    system("git", "-C", @root, "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "-c", "core.autocrlf=false", *, exception: true)
  end
end
