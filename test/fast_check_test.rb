# frozen_string_literal: true

require "open3"
require_relative "test_helper"
require_relative "../tasks/fast_check"

# What the fast check before a push reads from git: which commits are
# about to be pushed, and which files they and the working tree change.
class FastCheckTest < Minitest::Test
  parallelize_me!

  # A repository, built once because git is the slow part, that each
  # test copies: two commits on trunk, the second of which adds lib/b.rb,
  # deletes gone.rb, and renames old.rb to new.rb.
  module Fixture
    # Tests on several threads ask for the repository at once: one builds
    # it, and the others wait for it.
    BUILDING = Mutex.new

    def self.root
      BUILDING.synchronize { @root ||= build.tap { |root| Minitest.after_run { FileUtils.rm_rf(root) } } }
    end

    # The two commits' ids, the first one's first.
    def self.commits
      repository = root
      BUILDING.synchronize { @commits ||= git(repository, "rev-list", "--reverse", "HEAD").split }
    end

    def self.build
      root = Dir.mktmpdir("fast-check")
      git(root, "init", "-q", "--template=", "--initial-branch=trunk")
      write(root, "lib/a.rb" => "a\n", "gone.rb" => "gone\n", "old.rb" => "same old\nsame old\nsame old\n", "README.md" => "readme\n")
      commit(root)
      write(root, "lib/b.rb" => "b\n")
      git(root, "rm", "-q", "gone.rb")
      git(root, "mv", "old.rb", "new.rb")
      commit(root)
      root
    end

    def self.write(root, files)
      files.each do |path, content|
        FileUtils.mkdir_p(File.dirname(File.join(root, path)))
        File.write(File.join(root, path), content)
      end
    end

    def self.commit(root)
      git(root, "add", "--all")
      git(root, "commit", "-q", "-m", "commit")
    end

    def self.git(root, *)
      out, err, status = Open3.capture3("git", "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", *, chdir: root)
      raise "git #{[*].join(' ')}: #{err}" unless status.success?

      out
    end
  end

  def setup
    @root = Dir.mktmpdir("fast-check-copy")
    FileUtils.cp_r(File.join(Fixture.root, "."), @root)
    @start, @head = Fixture.commits
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def test_the_commits_checked_are_those_since_the_base_named
    check = FastCheck.new(root: @root, base: @start)

    assert_equal [@head], check.commits
    assert_equal @start, check.base
  end

  def test_a_base_that_is_a_ref_is_resolved_to_the_commit_the_checked_commits_sit_on
    git("tag", "start", @start)

    assert_equal [@head], FastCheck.new(root: @root, base: "start").commits
  end

  def test_a_base_that_names_no_commit_is_refused_by_name
    error = assert_raises(FastCheck::Error) { FastCheck.new(root: @root, base: "nowhere").base }

    assert_equal "nowhere names no commit", error.message
  end

  # The upstream is one commit nearer HEAD than origin/trunk is: with no
  # base named, it is the one the commits sit on.
  def test_with_no_base_named_the_commits_are_those_since_where_head_left_its_upstream
    git("update-ref", "refs/remotes/origin/trunk", @start)
    git("update-ref", "refs/remotes/origin/main", @head)
    git("config", "remote.origin.url", "https://example.com/origin.git")
    git("config", "remote.origin.fetch", "+refs/heads/*:refs/remotes/origin/*")
    git("config", "branch.trunk.remote", "origin")
    git("config", "branch.trunk.merge", "refs/heads/main")
    Fixture.write(@root, "lib/c.rb" => "c\n")
    Fixture.commit(@root)

    assert_equal 1, FastCheck.new(root: @root).commits.size
  end

  def test_with_no_upstream_the_commits_are_those_since_origin_trunk
    git("update-ref", "refs/remotes/origin/trunk", @start)

    assert_equal [@head], FastCheck.new(root: @root).commits
  end

  def test_with_no_base_known_it_stops_and_asks_for_one_instead_of_reading_the_last_commit_alone
    error = assert_raises(FastCheck::Error) { FastCheck.new(root: @root).commits }

    assert_match(%r{no base to check the commits since: .*@\{upstream\}, origin/trunk.*pass the base, as bin/check BASE}, error.message)
  end

  def test_a_git_command_that_fails_is_reported_with_its_words_and_the_folder
    check = FastCheck.new(root: @root, base: "HEAD")
    base = check.base
    FileUtils.rm_rf(File.join(@root, ".git"))

    error = assert_raises(FastCheck::Error) { check.commits }

    assert_equal "git rev-list #{base}..HEAD failed in #{@root}", error.message
  end

  def test_the_changed_files_are_those_the_commits_and_the_working_tree_change_sorted
    Fixture.write(@root, "lib/a.rb" => "changed\n", "untracked.rb" => "new\n")

    assert_equal %w[gone.rb lib/a.rb lib/b.rb new.rb old.rb untracked.rb], FastCheck.new(root: @root, base: @start).changed
  end

  def test_a_file_that_is_no_longer_there_is_changed_but_not_present
    check = FastCheck.new(root: @root, base: @start)

    assert_equal %w[gone.rb lib/b.rb new.rb old.rb], check.changed
    assert_equal %w[lib/b.rb new.rb], check.present
  end

  def test_the_files_among_the_targets_are_the_changed_ones_the_lint_reads
    assert_equal %w[lib/b.rb], FastCheck.new(root: @root, base: @start).among(%w[lib/a.rb lib/b.rb tasks/x.rb])
  end

  def test_a_change_to_lib_sig_or_the_steepfile_is_a_change_to_typed_code
    {
      "lib/a.rb" => true,
      "sig/a.rbs" => true,
      "Steepfile" => true,
      "README.md" => false,
      "tasks/x.rb" => false,
      "docs/lib/a.rb" => false,
      "Steepfile.lock" => false,
    }.each { |path, typed| assert_equal typed, changing(path, &:typed?), path }
  end

  def test_a_change_to_documented_code_is_one_rdoc_counts
    {
      "lib/a.rb" => true,
      "sig/a.rbs" => true,
      "README.rdoc" => true,
      "sig/shims/a.rbs" => false,
      "tasks/x.rb" => false,
    }.each { |path, documented| assert_equal documented, changing(path, &:documented?), path }
  end

  def test_a_change_to_rubocops_configuration_or_the_lockfile_restyles_every_file
    {
      ".rubocop.yml" => true,
      ".rubocop_todo.yml" => true,
      "Gemfile.lock" => true,
      "lib/.rubocop.yml" => false,
      "Gemfile" => false,
      "lib/a.rb" => false,
    }.each { |path, restyled| assert_equal restyled, changing(path, &:restyled?), path }
  end

  # What the block says of a check, from HEAD, of a copy of the
  # repository in which +path+ alone changed.
  private def changing(path)
    Dir.mktmpdir("fast-check-change") do |copy|
      FileUtils.cp_r(File.join(Fixture.root, "."), copy)
      Fixture.write(copy, path => "changed\n")
      yield FastCheck.new(root: copy, base: "HEAD")
    end
  end

  private def git(*) = Fixture.git(@root, *)
end
