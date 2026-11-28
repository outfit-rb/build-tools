# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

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

  def test_the_c_is_the_launchers_and_the_mobile_embedding_apis
    sources = LintFiles.c(ROOT)

    assert_includes sources, "runtime/launcher/unix.c"
    assert_includes sources, "runtime/mobile/mobile.h"
    assert(sources.all? { |path| path.match?(%r{\Aruntime/(?:launcher|mobile)/.*\.[ch]\z}) })
  end

  def test_the_workflows_are_github_actions
    assert_includes LintFiles.workflows(ROOT), ".github/workflows/fast.yml"
  end

  def test_the_usage_specs_are_the_tracked_files_that_end_in_usage_kdl
    assert_equal ["docs/reference/fledge.usage.kdl"], LintFiles.usage_specs(ROOT)
  end

  def test_a_file_a_build_left_in_the_working_copy_is_in_none_of_the_gates_lists
    in_repository(
      tracked: %w[lib/a.rb lib/a.txt examples/x/main.rb examples/x/README.md sig/a.rbs exe/b.rb README.rdoc bin/s],
      untracked: %w[examples/x/vendor/cache/rice-4.12.0/lib/rice.rb lib/scratch.rb exe/scratch.rb]
    ) do |root|
      assert_equal %w[README.rdoc examples/x/main.rb lib/a.rb], LintFiles.documented(root).sort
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

  def test_a_tool_is_found_on_path_with_windows_executable_extensions
    Dir.mktmpdir do |dir|
      name = Gem.win_platform? ? "shellcheck.exe" : "shellcheck"
      File.write(File.join(dir, name), "")
      File.chmod(0o755, File.join(dir, name))
      env = { "PATH" => ["/nowhere", dir].join(File::PATH_SEPARATOR), "PATHEXT" => ".com;.exe" }

      assert_equal [File.join(dir, name), nil], [LintFiles.which("shellcheck", env), LintFiles.which("actionlint", env)]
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
