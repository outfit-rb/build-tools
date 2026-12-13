# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/lint_files"
require_relative "../tasks/fast_check"
require "open3"

# The files the gate's lints read in this repository, which the fast
# check narrows to those a change touches, and how both find a tool on
# PATH.
class LintFilesTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def test_the_shell_scripts_are_the_tracked_ones_that_start_with_a_shells_shebang
    scripts = LintFiles.shell(ROOT)

    assert_includes scripts, "bin/setup"
    assert_includes scripts, ".github/scripts/windows-ruby-env.sh"
    refute_includes scripts, "bin/check"
  end

  def test_the_workflows_are_the_yaml_files_git_tracks_in_github_workflows
    in_repository(
      tracked: %w[.github/workflows/a.yml .github/workflows/b.yaml .github/workflows/README.md .github/scripts/c.yml],
      untracked: %w[.github/workflows/scratch.yml]
    ) do |root|
      assert_equal %w[.github/workflows/a.yml .github/workflows/b.yaml], LintFiles.workflows(root).sort
    end
  end

  def test_a_file_a_build_left_in_the_working_copy_is_in_none_of_the_gates_lists
    in_repository(
      tracked: %w[lib/a.rb lib/a.txt examples/x/main.rb examples/x/README.md sig/a.rbs sig/shims/c.rbs exe/b.rb README.rdoc bin/s],
      untracked: %w[examples/x/vendor/cache/rice-4.12.0/lib/rice.rb lib/scratch.rb exe/scratch.rb]
    ) do |root|
      assert_equal %w[README.rdoc examples/x/main.rb lib/a.rb sig/a.rbs], LintFiles.documented(root).sort
      assert_equal %w[exe/b.rb lib/a.rb], LintFiles.rated(root).sort
      assert_equal %w[examples/x/main.rb exe/b.rb lib/a.rb], LintFiles.ruby(root, inspected: Dir.glob("**/*.rb", base: root)).sort
    end
  end

  def test_a_tracked_file_deleted_from_the_working_copy_is_in_no_list
    in_repository(tracked: %w[lib/a.rb lib/gone.rb], untracked: []) do |root|
      File.delete(File.join(root, "lib/gone.rb"))

      assert_equal %w[lib/a.rb], LintFiles.documented(root)
    end
  end

  def test_the_documented_files_are_the_ones_the_fast_check_counts
    assert_same LintFiles::DOCUMENTED, FastCheck::DOCUMENTED
  end

  # A file is an executable by its extension on Windows, and by its mode
  # elsewhere.
  def test_a_tool_is_found_on_path
    Dir.mktmpdir do |dir|
      tool = Gem.win_platform? ? "shellcheck.exe" : "shellcheck"
      path = executable(dir, tool)
      env = { "PATH" => ["/nowhere", dir].join(File::PATH_SEPARATOR) }

      assert_equal [path, nil], [LintFiles.which(tool, env, windows: false), LintFiles.which("actionlint", env, windows: false)]
    end
  end

  # cmd finds shellcheck.exe for "shellcheck", by the extensions PATHEXT
  # lists; a system that does no such thing finds only the name it is given.
  def test_a_tool_is_found_with_the_extensions_pathext_lists_only_on_windows
    Dir.mktmpdir do |dir|
      path = executable(dir, "shellcheck.exe")
      env = { "PATH" => dir, "PATHEXT" => ".com;.exe".tr(";", File::PATH_SEPARATOR) }

      assert_equal [path, nil], [LintFiles.which("shellcheck", env, windows: true), LintFiles.which("shellcheck", env, windows: false)]
    end
  end

  def test_neither_a_file_that_is_no_executable_nor_a_folder_is_a_tool
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "shellcheck"), "")
      File.chmod(0o644, File.join(dir, "shellcheck"))
      Dir.mkdir(File.join(dir, "actionlint"))

      assert_equal [nil, nil], %w[shellcheck actionlint].map { |name| LintFiles.which(name, { "PATH" => dir }, windows: false) }
    end
  end

  # What RuboCop's configuration selects under the folder it runs in,
  # which is the repository's root when a check runs.
  def test_rubocops_files_are_those_its_configuration_selects_under_the_current_folder
    Dir.mktmpdir do |root|
      File.write(File.join(root, ".rubocop.yml"), "AllCops:\n  Exclude:\n    - skipped.rb\n")
      %w[a.rb skipped.rb notes.txt].each { |name| File.write(File.join(root, name), "") }

      assert_equal %w[a.rb], Dir.chdir(root) { LintFiles.rubocop_inspects }
    end
  end

  private def executable(dir, name)
    File.join(dir, name).tap do |path|
      File.write(path, "")
      File.chmod(0o755, path)
    end
  end

  # A git repository in a temporary folder whose +tracked+ files git
  # tracks, and whose +untracked+ ones it does not, though the working
  # copy holds them all.
  private def in_repository(tracked:, untracked:)
    Dir.mktmpdir do |root|
      (tracked + untracked).each do |path|
        FileUtils.mkdir_p(File.dirname(File.join(root, path)))
        File.write(File.join(root, path), "")
      end
      _out, status = Open3.capture2e("git", "init", "-q", chdir: root)
      assert_predicate status, :success?
      _out, status = Open3.capture2e("git", "add", "--", *tracked, chdir: root)
      assert_predicate status, :success?
      yield root
    end
  end
end
