# frozen_string_literal: true

require "open3"
require "tmpdir"
require_relative "test_helper"

# .github/scripts/release-docs.sh, which docs.yml runs to rewrite a
# calling repository's docs and push the change: run as the job runs it,
# from the root of a copy of this repository's code, with the caller's
# trunk checked out in .caller from a repository on this computer.
class ReleaseDocsScriptTest < Minitest::Test
  SCRIPT = File.expand_path("../.github/scripts/release-docs.sh", __dir__)
  ROOT = File.expand_path("..", __dir__)

  # A copy of this repository's code, which the script runs, and the
  # calling repository it pushes to, made once, since copying and git are
  # the slow parts; each test checks the caller out again.
  module Fixture
    def self.root
      @root ||= build.tap { |root| Minitest.after_run { FileUtils.rm_rf(root) } }
    end

    def self.build
      root = Dir.mktmpdir("release-docs")
      %w[tasks lib].each { |folder| FileUtils.cp_r(File.join(ROOT, folder), root) }
      work = File.join(root, "work")
      FileUtils.mkdir_p(File.join(work, "docs"))
      File.write(File.join(work, "docs", "index.md"), "# Outfit\n\nDownload [the newest release](https://github.com/outfit-rb/builds/releases/latest).\n")
      git(root, "init", "--quiet", "--initial-branch=trunk", work)
      git(work, "add", ".")
      git(work, "commit", "--quiet", "-m", "docs: start")
      git(root, "clone", "--quiet", "--bare", work, File.join(root, "origin.git"))
      root
    end

    def self.git(folder, *)
      system("git", "-C", folder, "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", *, exception: true)
    end
  end

  def setup
    @root = Fixture.root
    @origin = File.join(@root, "origin.git")
    FileUtils.rm_rf(File.join(@root, ".caller"))
    Fixture.git(@root, "clone", "--quiet", "--branch", "trunk", @origin, ".caller")
    @output = File.join(@root, "output")
    FileUtils.rm_f(@output)
  end

  def test_docs_that_show_no_release_are_left_as_they_are
    tip = trunk

    _out, err, status = run_script("docs")

    assert_predicate status, :success?, err
    assert_equal "pushed=false\n", File.read(@output)
    assert_equal tip, trunk
  end

  def test_a_folder_or_a_page_outside_the_calling_repository_is_refused
    ["../docs", "/docs", "docs/../../x", "docs\\x"].each do |folder|
      out, _err, status = run_script("docs #{folder}")

      refute_predicate status, :success?, folder
      assert_equal "::error::#{folder} is not a path inside the calling repository\n", out
    end
    out, _err, status = run_script("docs", page: "docs/../../exceptions.md")

    refute_predicate status, :success?
    assert_equal "::error::docs/../../exceptions.md is not a path inside the calling repository\n", out
  end

  # The job runs the task with Ruby alone, so the script runs here
  # without the Bundler that bundle exec loads into every Ruby it starts,
  # whose Gemfile.lock can name a default gem's older version.
  UNBUNDLED = %w[RUBYOPT RUBYLIB BUNDLE_GEMFILE BUNDLE_BIN_PATH BUNDLER_SETUP BUNDLER_VERSION].to_h { [it, nil] }.freeze

  private def run_script(folders, page: "")
    env = { **UNBUNDLED, "RELEASE_DOCS_RELEASES" => "outfit-rb/builds", "RELEASE_DOCS_MASTER" => "outfit-rb/builds-dev", "RELEASE_DOCS_FOLDERS" => folders, "RELEASE_DOCS_PAGE" => page, "GITHUB_OUTPUT" => @output, "GITHUB_TOKEN" => "" }
    Open3.capture3(env, "bash", SCRIPT, chdir: @root)
  end

  private def trunk = Open3.capture2("git", "-C", @origin, "rev-parse", "trunk").first.chomp
end
