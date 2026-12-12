# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/coverage_floors"
require "json"
require "yaml"

# How bin/check raises a system's coverage floors to what the unit tests
# cover, and says which moved.
class CoverageFloorsTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    @baseline = File.join(@dir, "floors.yml")
    @coverage = File.join(@dir, "coverage.json")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def floors = CoverageFloors.new(baseline: @baseline, coverage: @coverage)

  # Writes coverage.json as SimpleCov's JSON formatter would, of +files+,
  # each path with its lines, the lines missed, its branches, and the
  # branches missed.
  def measured(files)
    coverage = files.transform_values { |counts| file_coverage(*counts) }
    File.write(@coverage, JSON.generate("coverage" => coverage))
  end

  def file_coverage(lines, missed_lines, branches, missed_branches)
    {
      "lines_covered_percent" => 100.0 * (lines - missed_lines) / lines,
      "missed_lines" => missed_lines,
      "branches_covered_percent" => 100.0 * (branches - missed_branches) / branches,
      "missed_branches" => missed_branches,
    }
  end

  def floor(lines_percent, lines_missed, branches_percent, branches_missed)
    { "lines" => { "percent" => lines_percent, "missed" => lines_missed }, "branches" => { "percent" => branches_percent, "missed" => branches_missed } }
  end

  def recorded(entries)
    File.write(@baseline, YAML.dump(entries))
  end

  def test_a_floor_rises_to_what_the_tests_now_cover_and_names_its_file
    recorded("lib/a.rb" => floor(50.0, 5, 50.0, 2), "lib/b.rb" => floor(90.0, 1, 75.0, 1))
    measured("lib/a.rb" => [10, 2, 4, 2], "lib/b.rb" => [10, 1, 4, 1])

    assert_equal %w[lib/a.rb], floors.tighten
    assert_equal({ "lines" => { "percent" => 80.0, "missed" => 2 }, "branches" => { "percent" => 50.0, "missed" => 2 } },
      YAML.safe_load_file(@baseline).fetch("lib/a.rb"))
  end

  def test_the_floor_of_a_file_no_longer_counted_goes
    recorded("lib/a.rb" => floor(50.0, 5, 50.0, 2), "lib/gone.rb" => floor(10.0, 9, 0.0, 2))
    measured("lib/a.rb" => [10, 5, 4, 2])

    assert_equal %w[lib/gone.rb], floors.tighten
    assert_equal %w[lib/a.rb], YAML.safe_load_file(@baseline).keys
  end

  def test_floors_the_tests_still_meet_exactly_stay_and_name_nothing
    recorded("lib/a.rb" => floor(50.0, 5, 50.0, 2))
    measured("lib/a.rb" => [10, 5, 4, 2])

    assert_empty floors.tighten
  end

  def test_a_system_with_no_floors_yet_gets_a_floor_for_every_file_and_names_its_floors
    measured("lib/a.rb" => [10, 5, 4, 2])

    assert_equal [@baseline], floors.tighten
    assert_equal %w[lib/a.rb], YAML.safe_load_file(@baseline).keys
  end

  def test_coverage_no_run_wrote_is_an_error_that_says_so
    recorded("lib/a.rb" => floor(50.0, 5, 50.0, 2))

    error = assert_raises(CoverageFloors::Error) { floors.tighten }

    assert_includes error.message, @coverage
  end

  def test_floors_that_are_no_yaml_are_an_error_that_names_their_file
    File.write(@baseline, "lib/a.rb: [")
    measured("lib/a.rb" => [10, 5, 4, 2])

    error = assert_raises(CoverageFloors::Error) { floors.tighten }

    assert_includes error.message, @baseline
  end
end
