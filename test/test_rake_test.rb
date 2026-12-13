# frozen_string_literal: true

require "json"
require "simplecov"
require "yaml"
require_relative "test_helper"
require_relative "support/rake_file"

# The step of bin/check that raises a system's coverage floors to what
# the unit tests covered (tasks/test.rake, rake coverage:floors), run on
# floors and a coverage report that the test writes.
class TestRakeTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir("floors")
    @floors = File.join(@dir, "floors.yml")
    @task = RakeFile.application("test.rake")["coverage:floors"]
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def test_floors_below_what_the_tests_covered_rise_and_the_run_fails_naming_the_file_and_the_floors
    recorded("lib/a.rb" => floor(50.0, 5))
    measured("lib/a.rb" => { "lines_covered_percent" => 80.0, "missed_lines" => 2, "branches_covered_percent" => 100.0, "missed_branches" => 0 })

    error = nil
    assert_output(nil, /rose to it/) { error = assert_raises(SystemExit) { run_task } }

    assert_equal "❌ The unit tests cover more of lib/a.rb than #{@floors} records; the floors there rose to it: commit #{@floors}", error.message
    assert_equal 2, YAML.safe_load_file(@floors).dig("lib/a.rb", "lines", "missed")
  end

  def test_floors_the_tests_only_match_leave_the_run_as_it_is
    recorded("lib/a.rb" => floor(80.0, 2))
    measured("lib/a.rb" => { "lines_covered_percent" => 80.0, "missed_lines" => 2, "branches_covered_percent" => 100.0, "missed_branches" => 0 })

    run_task

    assert_equal 2, YAML.safe_load_file(@floors).dig("lib/a.rb", "lines", "missed")
  end

  private def floor(percent, missed)
    { "lines" => { "percent" => percent, "missed" => missed }, "branches" => { "percent" => 100.0, "missed" => 0 } }
  end

  private def recorded(entries) = File.write(@floors, YAML.dump(entries))

  private def measured(files) = File.write(File.join(@dir, "coverage.json"), JSON.generate("coverage" => files))

  # Runs the task as bin/check does, with SimpleCov pointed at this
  # test's floors and report in place of the run's, which it puts back.
  private def run_task
    baseline = SimpleCov.baseline_file
    coverage = SimpleCov.coverage_dir
    SimpleCov.baseline_file(@floors)
    SimpleCov.coverage_dir(@dir)
    RakeFile.within(@task.application) { @task.execute }
  ensure
    SimpleCov.baseline_file(baseline)
    SimpleCov.coverage_dir(coverage)
  end
end
