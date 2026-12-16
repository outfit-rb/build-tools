# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/checkout"
require_relative "support/fake_tools"
require_relative "support/task_script"

# The lint tasks that `rake lint` and the gate run (tasks/lint.rake), each
# started as a caller starts it on a repository that a test builds, with
# programs that record how they were called in place of the tools a
# task runs.
class LintRakeTest < Minitest::Test
  parallelize_me!

  # How the REUSE tool is run: from the environment uv.lock pins, on the
  # interpreter that is on PATH, from wheels alone.
  REUSE = "uv run --project #{File.join(TaskScript::ROOT, '.config', 'reuse')} --frozen --no-build --no-python-downloads " \
    "--python-preference only-system reuse lint".freeze

  CLEAN = "# frozen_string_literal: true\n\nputs 1\n"
  RUBOCOP = "AllCops:\n  SuggestExtensions: false\n  NewCops: disable\nStyle/Documentation:\n  Enabled: false\n"
  # The wrapper of a test's Rakefile: the lint tasks and the RBS ones the
  # lint of everything includes.
  RAKEFILE = %w[lint steep].map { |name| %(load "#{File.join(TaskScript::ROOT, 'tasks', "#{name}.rake")}"\n) }.join

  def setup
    @tools = FakeTools.new("bundle", "ruby", "uv", "shellcheck", "actionlint", "alibi")
    @checkout = Checkout.new
    @checkout.track(".rubocop.yml" => RUBOCOP, "lib/a.rb" => CLEAN, "bin/run" => "#!/bin/sh\necho run\n", ".github/workflows/ci.yml" => "name: ci\n")
  end

  def teardown
    @tools.remove
    @checkout.remove
  end

  def test_the_lint_of_everything_runs_every_tool_on_what_git_tracks_and_passes
    _out, err, status = rake("lint")

    assert_predicate status, :success?, err
    commands = @tools.commands
    assert_includes commands, "bundle exec rake rdoc:coverage"
    assert_includes commands, "bundle exec rubycritic --no-browser lib/a.rb"
    assert_includes commands, REUSE
    assert_includes commands, "shellcheck bin/run"
    assert_includes commands, "actionlint -shellcheck=#{@tools.which('shellcheck')}"
    assert_includes commands, "alibi"
    assert_equal 1, commands.grep(/\Abundle exec rbs /).size
  end

  def test_rubocop_passes_files_it_has_no_offense_in_and_fails_the_task_for_one_it_has
    _out, err, status = rake("rubocop")

    assert_predicate status, :success?, err

    @checkout.write("lib/a.rb" => "# frozen_string_literal: true\n\nputs 1 \n")
    _out, err, status = rake("rubocop")

    assert_equal 1, status.exitstatus
    assert_includes err, "❌ RuboCop found offenses"
  end

  def test_the_gate_fixes_the_offenses_rubocop_can_correct_and_the_headers_of_ruby_files
    @checkout.track("lib/a.rb" => "# frozen_string_literal: true\n\nputs 1 \n", "lib/h.rb" => unwrapped)

    out, err, status = rake("lint:fix")

    assert_predicate status, :success?, err
    assert_equal CLEAN, @checkout.read("lib/a.rb")
    assert_includes out, "  Normalized lib/h.rb\nFixed 1 files.\n"
    assert_includes @checkout.read("lib/h.rb"), "#--\n# SPDX-FileCopyrightText"
  end

  def test_normalizing_headers_says_when_every_header_is_in_shape
    out, err, status = rake("reuse:normalize_ruby")

    assert_predicate status, :success?, err
    assert_equal "All Ruby files properly normalized!\n", out
  end

  def test_rubocop_and_its_fix_have_nothing_to_do_where_no_file_is_tracked
    Dir.mktmpdir do |empty|
      _out, err, status = rake("rubocop", "lint:fix:rubocop", chdir: empty)

      assert_predicate status, :success?, err
      assert_empty @tools.commands
    end
  end

  def test_the_reuse_alias_runs_the_reuse_lint
    rake("reuse")

    assert_equal [REUSE], @tools.commands
  end

  def test_the_reuse_tool_keeps_its_environment_in_the_ignored_tmp_folder
    rake("reuse")

    assert_equal [File.join(File.realpath(@checkout.root), "tmp", "reuse")], @tools.project_environments("uv")
  end

  def test_no_shell_script_tracked_leaves_shellcheck_unasked
    @checkout.git("rm", "-q", "-f", "bin/run")

    rake("lint:shell")

    assert_empty @tools.commands
  end

  def test_workflows_need_shellcheck_on_path_to_check_the_scripts_actionlint_would_leave_unread
    bare = FakeTools.new("actionlint")
    _out, err, status = rake("lint:workflows", tools: bare)

    assert_equal 1, status.exitstatus
    assert_includes err, "❌ lint:workflows needs shellcheck on PATH; mise install puts it there"
    assert_empty bare.commands
  ensure
    bare&.remove
  end

  def test_alibi_runs_outside_the_bundle_and_fails_when_it_is_not_on_path
    rake("lint:alibi")

    assert_equal ["alibi"], @tools.commands

    bare = FakeTools.new("bundle")
    _out, err, status = rake("lint:alibi", tools: bare)

    assert_equal 1, status.exitstatus
    assert_includes err, "❌ lint:alibi needs alibi on PATH; mise install puts it there"
  ensure
    bare&.remove
  end

  private def unwrapped
    "# frozen_string_literal: true\n\n# SPDX-FileCopyrightText: 2026 someone\n# SPDX-License-Identifier: MIT\n\nputs 2\n"
  end

  # Runs rake on the lint tasks, in the checkout (or +chdir+), with the
  # programs of +tools+ first on PATH. A tool +tools+ lacks stays out of
  # PATH: PATH holds the folder of the programs and the folder of Ruby.
  private def rake(*, tools: @tools, chdir: @checkout.root)
    Dir.mktmpdir("rakefile") do |folder|
      rakefile = File.join(folder, "Rakefile")
      File.write(rakefile, RAKEFILE)
      env = tools.env.merge("RUBY" => tools.path("ruby"))
      env["PATH"] = [tools.folder, File.dirname(RbConfig.ruby)].join(File::PATH_SEPARATOR) unless tools.equal?(@tools)
      # A program outside the bundle finds the programs the bundle's PATH
      # was before the bundle: the PATH this test gives, not the run's.
      env["BUNDLER_ORIG_PATH"] = env.fetch("PATH")
      TaskScript.rake(*, rakefile:, env:, chdir:)
    end
  end
end
