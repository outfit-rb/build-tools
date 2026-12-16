# frozen_string_literal: true

require "json"
require "yaml"
require_relative "test_helper"
require_relative "support/task_script"
require_relative "../tasks/pin_hold"

# The tasks that CI's workflows and contributors start as scripts,
# `ruby tasks/NAME ARGUMENTS`, each asked what a caller who gives it too
# little to go on is told, and with no network and no change to this
# checkout. Each task's code is tested where its class is; these tests
# show that running the file reaches it, with the status and the words a
# caller reads.
class TaskScriptsTest < Minitest::Test
  parallelize_me!

  def test_the_license_audit_needs_a_platform
    out, err, status = TaskScript.run("license_audit.rb")

    assert_equal 1, status.exitstatus
    assert_equal "", out
    assert_includes err, "missing argument: --platform"
  end

  def test_release_files_says_how_it_is_called_when_it_is_given_no_folder
    out, err, status = TaskScript.run("release_files.rb")

    assert_equal 2, status.exitstatus
    assert_equal "", out
    assert_equal "usage: ruby tasks/release_files.rb [--each] FOLDER\n", err
  end

  def test_release_files_names_what_an_empty_folder_lacks
    Dir.mktmpdir do |folder|
      _out, err, status = TaskScript.run("release_files.rb", "--each", folder)

      assert_equal 1, status.exitstatus
      assert_equal "#{folder} doesn't hold the files a release publishes:\n  no platform's files\n", err
    end
  end

  def test_pin_check_refuses_a_report_that_has_no_such_pin
    in_report([]) do |report|
      _out, err, status = TaskScript.run("pin_check.rb", report, "ruby")

      assert_equal 1, status.exitstatus
      assert_equal "#{report} has no ruby\n", err
    end
  end

  def test_pin_move_refuses_a_report_that_finds_no_such_pin_behind
    in_report([{ "name" => "ruby", "status" => "current" }]) do |report|
      _out, err, status = TaskScript.run("pin_move.rb", report, "ruby")

      assert_equal 1, status.exitstatus
      assert_equal "#{report} does not find ruby behind\n", err
    end
  end

  def test_pin_hold_lists_the_holds_inputs_upstreams_yml_records_and_writes_nothing
    path = File.join(TaskScript::ROOT, "inputs", "upstreams.yml")
    before = File.read(path)
    expected = PinHold.listed(before).sort.map { |name, hold| "#{PinHold.line(name, hold)}\n" }.join

    out, err, status = TaskScript.run("pin_hold.rb", "list")

    assert_predicate status, :success?, err
    assert_equal expected, out
    assert_equal before, File.read(path)
  end

  def test_pin_hold_stops_at_a_caller_that_holds_no_pins
    Dir.mktmpdir do |folder|
      out, err, status = TaskScript.run("pin_hold.rb", "--caller", folder)

      assert_equal 1, status.exitstatus
      assert_equal "", out
      assert_includes err, "inputs/sources.yml"
    end
  end

  # Leaving every upstream out leaves nothing to ask GitHub or anyone else.
  def test_the_pin_watch_writes_an_empty_report_when_it_leaves_every_upstream_out
    root = TaskScript::ROOT
    names = PinWatch.watched(YAML.safe_load_file(File.join(root, "inputs", "upstreams.yml")).fetch("watched"), YAML.safe_load_file(File.join(root, "inputs", "sources.yml"))).keys
    Dir.mktmpdir do |folder|
      report = File.join(folder, "report.json")

      out, err, status = TaskScript.run("pin_watch.rb", *names.flat_map { |name| ["--leave", name] }, report)

      assert_predicate status, :success?, err
      assert_equal "", out
      assert_equal [], JSON.parse(File.read(report))
    end
  end

  def test_the_tools_pin_says_how_it_is_called_when_it_is_given_no_caller
    out, err, status = TaskScript.run("tools_pin.rb")

    assert_equal 1, status.exitstatus
    assert_equal "", out
    assert_equal "ruby tasks/tools_pin.rb --caller DIR [--message FILE] [--changelog FILE]\n", err
  end

  def test_the_patches_pin_says_how_it_is_called_when_it_is_given_no_caller
    out, err, status = TaskScript.run("patches_pin.rb")

    assert_equal 1, status.exitstatus
    assert_equal "", out
    assert_equal "ruby tasks/patches_pin.rb --caller DIR [--message FILE] [--changelog FILE]\n", err
  end

  def test_ruby_issues_says_how_it_is_called_when_it_is_given_no_run
    _out, err, status = TaskScript.run("ruby_issues.rb")

    assert_equal 1, status.exitstatus
    assert_equal "usage: ruby tasks/ruby_issues.rb RECORDS RUN [TAG [MAPPING]] < TOKEN\n", err
  end

  def test_ruby_issues_needs_a_token_on_standard_input
    out, err, status = TaskScript.run("ruby_issues.rb", "records", "https://example.test/runs/7", stdin: " \n")

    assert_equal 1, status.exitstatus
    assert_equal "", out
    assert_equal "ruby tasks/ruby_issues.rb: no GitHub token on standard input\n", err
  end

  def test_the_vulnerability_watch_needs_a_token_on_standard_input
    _out, err, status = TaskScript.run("vulnerability_watch.rb", stdin: "\n")

    assert_equal 1, status.exitstatus
    assert_equal "ruby tasks/vulnerability_watch.rb: no GitHub token on standard input\n", err
  end

  def test_ruby_spec_says_how_it_is_called_when_it_is_given_no_platform_or_a_kind_it_does_not_know
    ["", "x86_64-linux bogus"].each do |arguments|
      out, err, status = TaskScript.run("ruby_spec.rb", *arguments.split)

      assert_equal 1, status.exitstatus
      assert_equal "", out
      assert_equal "usage: ruby tasks/ruby_spec.rb PLATFORM [optin|released]\n", err
    end
  end

  def test_the_ruby_snapshot_says_how_it_is_called_when_it_is_given_no_folder
    _out, err, status = TaskScript.run("ruby_snapshot.rb")

    assert_equal 1, status.exitstatus
    assert_equal "usage: ruby tasks/ruby_snapshot.rb take FOLDER SHA256\n", err
  end

  def test_the_ruby_archive_refuses_a_platform_outfit_builds_no_ruby_for
    _out, err, status = TaskScript.run("ruby_archive.rb", "nonsense")

    assert_equal 1, status.exitstatus
    assert_includes err, "'nonsense' is not a platform Outfit builds rubies for."
  end

  def test_the_ruby_builder_refuses_a_platform_outfit_builds_no_ruby_for
    _out, err, status = TaskScript.run("ruby_builder.rb", "nonsense")

    assert_equal 1, status.exitstatus
    assert_includes err, "'nonsense' is not a platform Outfit builds rubies for."
  end

  # With no mise on PATH, setup stops where it asks mise what is missing.
  def test_setup_says_so_when_mise_is_not_installed
    Dir.mktmpdir do |nowhere|
      _out, err, status = TaskScript.run("setup.rb", env: { "PATH" => nowhere, "XDG_CACHE_HOME" => nowhere })

      assert_equal 1, status.exitstatus
      assert_equal "mise isn't installed. Please install it to continue: https://mise.jdx.dev\n", err
    end
  end

  private def in_report(findings)
    Dir.mktmpdir do |folder|
      report = File.join(folder, "report.json")
      File.write(report, JSON.generate(findings))
      yield report
    end
  end
end
