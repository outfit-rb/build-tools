# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/fake_tools"
require_relative "support/task_script"

# The tasks that `rake` runs from this repository's Rakefile, each started
# as a caller starts it, with programs that record how they were called
# in place of the tools a task runs.
class RakeTasksTest < Minitest::Test
  parallelize_me!

  def setup
    @tools = FakeTools.new("bundle", "ruby")
  end

  def teardown
    @tools.remove
  end

  def test_rake_with_no_task_runs_the_gate_in_order
    _out, err, status = TaskScript.rake("-n")

    assert_predicate status, :success?, err
    gate = err.scan(/^\*\* Invoke (lint:fix|test:all|lint|steep) /).flatten
    assert_equal %w[lint:fix test:all lint steep], gate
  end

  def test_steep_checks_the_types_with_the_bundles_steep
    _out, err, status = rake("steep")

    assert_predicate status, :success?, err
    assert_equal ["bundle exec steep check"], @tools.commands
  end

  def test_the_signatures_are_validated_against_rbss_core_library_and_the_standard_libraries_the_code_uses
    _out, err, status = rake("rbs:validate")

    assert_predicate status, :success?, err
    assert_equal 1, @tools.commands.size
    command = @tools.commands.first
    assert_match(/\Abundle exec rbs -r digest -r fileutils .* -r zlib -I sig validate\z/, command)
  end

  def test_the_signatures_and_the_code_are_checked_for_parity_by_the_script_with_the_folders_of_this_repository
    _out, err, status = rake("rbs:parity")

    assert_predicate status, :success?, err
    assert_equal ["ruby #{File.join(TaskScript::ROOT, 'tasks', 'rbs_parity.rb')} --sig sig --lib lib"], @tools.commands
  end

  def test_the_rbs_lint_validates_and_then_checks_parity
    _out, err, status = rake("lint:rbs")

    assert_predicate status, :success?, err
    assert_match(/\Abundle exec rbs /, @tools.commands.first)
    assert_match(/\Aruby .*rbs_parity\.rb /, @tools.commands.last)
  end

  # A whole run of the unit tests measures their coverage, as bin/check
  # and the gate run them; the other runs measure nothing.
  def test_the_unit_tests_run_with_coverage_and_leave_out_the_integration_tests
    script = test_script("test")

    assert_includes script, 'require "simplecov"; SimpleCov.start'
    assert_includes script, 'require "test/fast_check_test.rb"'
    refute_includes script, "test/integration/"
  end

  def test_the_integration_tests_run_by_themselves_with_no_coverage
    script = test_script("test:integration")

    assert_includes script, 'require "test/integration/embedder_script_test.rb"'
    refute_includes script, 'require "test/fast_check_test.rb"'
    refute_includes script, "simplecov"
  end

  def test_all_the_tests_run_together_with_coverage
    script = test_script("test:all")

    assert_includes script, 'require "test/fast_check_test.rb"'
    assert_includes script, 'require "test/integration/embedder_script_test.rb"'
    assert_includes script, 'require "simplecov"; SimpleCov.start'
  end

  def test_the_files_test_names_run_instead_and_measure_nothing
    script = test_script("test", env: { "TEST" => "test/fast_check_test.rb,test/setup_test.rb" })

    assert_equal %w[test/fast_check_test.rb test/setup_test.rb], script.scan(%r{require "(test/[^"]+)"}).flatten.sort
    refute_includes script, "simplecov"
  end

  def test_every_test_runs_with_ruby_warnings_on
    rake("test")

    assert_includes @tools.calls.first[1], "-w"
  end

  # Both tests give the kind of ruby a word that is none, so that no ruby
  # is built.
  def test_the_ruby_task_refuses_a_platform_outfit_builds_no_ruby_for
    _out, err, status = rake("ruby[nonsense]")

    assert_equal 1, status.exitstatus
    assert_includes err, "'nonsense' is not a platform Outfit builds rubies for."
  end

  def test_the_ruby_task_takes_this_computers_platform_when_it_is_given_none_and_refuses_a_kind_it_does_not_know
    _out, err, status = rake("ruby[,bogus]")

    assert_equal 1, status.exitstatus
    assert_includes err, "bogus is not a kind of ruby: write optin for the platform's opt-in ruby, or nothing for its default ruby"
  end

  # The program text rake gave Ruby to run the tests of task +name+.
  private def test_script(name, env: {})
    _out, err, status = rake(name, env:)
    assert_predicate status, :success?, err
    arguments = @tools.calls.fetch(0)[1]
    arguments.fetch(arguments.index("-e") + 1)
  end

  private def rake(*, env: {})
    TaskScript.rake(*, env: @tools.env.merge("RUBY" => @tools.path("ruby")).merge(env))
  end
end
