# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/fake_tools"
require_relative "support/task_script"

# `mise x -- ruby bin/check [BASE]`, which a contributor runs before a
# push: it sets the checkout up and then has mise run rake check on the
# commits since BASE. A program that records its calls takes mise's place,
# so that nothing is installed and no check runs.
class BinCheckTest < Minitest::Test
  parallelize_me!

  def teardown
    @tools&.remove
  end

  def test_it_sets_the_checkout_up_and_then_has_mise_run_the_check_since_the_base_named
    @tools = FakeTools.new("mise")

    _out, err, status = TaskScript.run("check", "abc123", env: @tools.env, folder: "bin")

    assert_predicate status, :success?, err
    assert_equal "mise x -- bundle exec rake check[abc123]", @tools.commands.last
    assert_includes @tools.commands, "mise ls --missing"
  end

  def test_with_no_base_named_the_check_finds_its_own
    @tools = FakeTools.new("mise")

    _out, err, status = TaskScript.run("check", env: @tools.env, folder: "bin")

    assert_predicate status, :success?, err
    assert_equal "mise x -- bundle exec rake check", @tools.commands.last
  end

  def test_a_setup_that_fails_stops_the_check_before_it_starts
    @tools = FakeTools.new("mise", statuses: { "mise" => 1 })

    out, err, status = TaskScript.run("check", env: @tools.env, folder: "bin")

    assert_equal 1, status.exitstatus
    assert_includes out, "+ mise ls --missing"
    assert_includes err, "❌ bin/check: tasks/setup.rb failed"
    assert_equal ["mise ls --missing"], @tools.commands
  end
end
