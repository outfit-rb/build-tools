# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/checkout"
require_relative "support/fake_tools"
require_relative "support/task_script"
require_relative "../tasks/lint_files"

# The fast check bin/check runs before a push (tasks/check.rake, rake
# check), started as bin/check starts it, on a repository that a test builds, whose
# last commit is the change to check. The tasks it hands the
# slow checks to, and the tools a lint runs, are programs and tasks that
# record how they were called.
class CheckRakeTest < Minitest::Test
  parallelize_me!

  CLEAN = "# frozen_string_literal: true\n\nputs 1\n"
  RUBOCOP = "AllCops:\n  SuggestExtensions: false\n  NewCops: disable\nStyle/Documentation:\n  Enabled: false\n"
  STEPS = %w[reuse:lint lint:alibi steep rbs:validate rbs:parity lint:safe_rdoc_coverage coverage:floors].freeze
  # The Rakefile of a test: the steps the check hands work to, each of
  # which writes its name in the file that STEP_LOG gives and fails when
  # FAIL_STEP gives its name, and then the task under test.
  RAKEFILE = <<~RUBY
    #{STEPS.inspect}.each do |step|
      task(step) do
        File.open(ENV.fetch("STEP_LOG"), "a") { |log| log.puts step }
        raise "\#{step} went wrong" if ENV["FAIL_STEP"] == step
      end
    end
    load "#{File.join(TaskScript::ROOT, 'tasks', 'check.rake')}"
  RUBY

  def setup
    @tools = tools("shellcheck", "actionlint")
    @checkout = Checkout.new
    @folder = Dir.mktmpdir("check-rake")
    @checkout.track(".rubocop.yml" => RUBOCOP, "README.md" => "readme\n", "lib/a.rb" => CLEAN, "lib/b.rb" => CLEAN, "bin/run" => "#!/bin/sh\necho 1\n", ".github/workflows/ci.yml" => "name: ci\n")
    @base = @checkout.commit("start")
  end

  def teardown
    @tools.remove
    @checkout.remove
    FileUtils.rm_rf(@folder)
  end

  def test_a_change_to_a_document_runs_the_checks_every_change_gets_and_nothing_else
    change("README.md" => "changed\n")

    out, err, status = check

    assert_predicate status, :success?, err
    assert_equal ["Checking 1 commit(s) since #{@base[0, 12]}", "✅ bin/check passed"], out.lines.map(&:chomp)
    assert_equal %w[reuse:lint lint:alibi coverage:floors], steps
  end

  def test_a_change_to_typed_and_documented_ruby_runs_rubocop_on_it_and_the_checks_of_types_and_docs
    change("lib/a.rb" => "#{CLEAN}puts 2\n")

    out, err, status = check

    assert_predicate status, :success?, err
    assert_includes out, "RuboCop on 1 changed file(s)\n"
    assert_equal %w[reuse:lint lint:alibi steep rbs:validate rbs:parity lint:safe_rdoc_coverage coverage:floors], steps
  end

  def test_a_change_to_rubocops_configuration_runs_rubocop_on_every_file
    change(".rubocop.yml" => "#{RUBOCOP}Layout/LineLength:\n  Max: 100\n")

    out, err, status = check

    assert_predicate status, :success?, err
    assert_includes out, "RuboCop on 2 changed file(s)\n"
  end

  def test_an_offense_rubocop_finds_fails_the_check_after_it_has_run_every_step
    change("lib/a.rb" => "# frozen_string_literal: true\n\nputs 1 \n")

    _out, err, status = check

    assert_equal 1, status.exitstatus
    assert_includes err, "❌ bin/check failed:\n  RuboCop\n"
    assert_includes steps, "coverage:floors"
  end

  def test_a_header_out_of_shape_fails_the_check_with_how_to_fix_it
    change("lib/h.rb" => "# frozen_string_literal: true\n\n# SPDX-FileCopyrightText: 2026 someone\n# SPDX-License-Identifier: MIT\n\nputs 2\n")

    _out, err, status = check

    assert_equal 1, status.exitstatus
    assert_match(%r{^  lib/h\.rb: line 3 is .*; run mise x -- bundle exec rake reuse:normalize_ruby$}, err)
  end

  def test_a_changed_shell_script_and_workflow_are_checked_with_shellcheck_and_actionlint
    change("bin/run" => "#!/bin/sh\necho 2\n", ".github/workflows/ci.yml" => "name: ci2\n")

    _out, err, status = check

    assert_predicate status, :success?, err
    assert_equal ["shellcheck bin/run", "actionlint -shellcheck=#{@tools.which('shellcheck')} .github/workflows/ci.yml"].sort, @tools.commands.sort
  end

  def test_a_lint_that_fails_fails_the_check_naming_the_files
    failing = tools("shellcheck", "actionlint", statuses: { "shellcheck" => 1 })
    change("bin/run" => "#!/bin/sh\necho 2\n")

    _out, err, status = check(tools: failing)

    assert_equal 1, status.exitstatus
    assert_includes err, "  #{File.basename(failing.which('shellcheck'))} on bin/run\n"
  ensure
    failing&.remove
  end

  def test_a_changed_shell_script_with_no_shellcheck_on_path_fails_the_check_and_says_how_to_get_it
    bare = tools("actionlint")
    change("bin/run" => "#!/bin/sh\necho 2\n")

    _out, err, status = check(tools: bare)

    assert_equal 1, status.exitstatus
    assert_includes err, "  bin/run: no shellcheck on PATH to check with; mise install puts it there\n"
  ensure
    bare&.remove
  end

  def test_a_step_that_fails_fails_the_check_and_names_the_step_after_the_others_have_run
    change("lib/a.rb" => "#{CLEAN}puts 2\n")

    _out, err, status = check(env: { "FAIL_STEP" => "steep" })

    assert_equal 1, status.exitstatus
    assert_includes err, "  rake steep: steep went wrong\n"
    assert_equal "coverage:floors", steps.last
  end

  def test_with_no_base_named_or_known_it_stops_and_asks_for_one
    change("README.md" => "changed\n")

    _out, err, status = check(base: nil)

    assert_equal 1, status.exitstatus
    assert_match(%r{^❌ no base to check the commits since: .*pass the base, as bin/check BASE$}, err)
  end

  def test_with_no_commits_since_the_base_it_fails_saying_it_had_nothing_to_check
    out, err, status = check(base: "HEAD")

    assert_equal 1, status.exitstatus
    assert_equal "❌ no commits since #{@base[0, 12]}: there was nothing to check; pass the base the commits sit on, as bin/check BASE\n", err
    refute_includes out, "passed"
    assert_empty steps
  end

  private def change(files)
    @checkout.track(files)
    @checkout.commit("change")
  end

  private def steps
    File.exist?(step_log) ? File.readlines(step_log, chomp: true) : []
  end

  private def step_log = File.join(@folder, "steps.log")

  # The programs of +names+ and git, alone on a PATH with Ruby's folder: a
  # program left out is one the computer lacks, whatever it has installed.
  private def tools(*names, statuses: {})
    FakeTools.new(*names, statuses:).pass_through("git")
  end

  # Runs the task as bin/check does, in the checkout, since +base+.
  private def check(base: @base, tools: @tools, env: {})
    rakefile = File.join(@folder, "Rakefile")
    File.write(rakefile, RAKEFILE)
    environment = tools.env.merge("STEP_LOG" => step_log, "PATH" => [tools.folder, File.dirname(RbConfig.ruby)].join(File::PATH_SEPARATOR)).merge(env)
    TaskScript.rake(base ? "check[#{base}]" : "check", rakefile:, env: environment, chdir: @checkout.root)
  end
end
