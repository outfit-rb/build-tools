# frozen_string_literal: true

require "minitest/test_task"
require_relative "test_tiers"

# Clear the default test task created by Minitest::TestTask if it exists
Rake::Task["test"].clear if Rake::Task.task_defined?("test")

# rake test runs the unit tier, rake test:integration the integration
# tier, and rake test:all both, as the gate does (tasks/test_tiers.rb).
# TEST names files to run instead, of either tier. Every test runs with
# Ruby's warnings on, so a warning shows in the gate's output instead of
# in a user's terminal.
#
# A run of every unit test measures their coverage (.simplecov), as
# bin/check and the gate run them. A run of named files covers only part
# of the code, and the integration tier alone the code its few tests
# reach, so those measure nothing.
named = ENV.fetch("TEST", nil)
{
  unit: "test",
  integration: "test:integration",
  all: "test:all",
}.each do |tier, name|
  Minitest::TestTask.create(name) do |t|
    t.test_globs = TestTiers.globs(tier, File.expand_path("..", __dir__), named:)
    t.test_prelude = %(require "simplecov"; SimpleCov.start) if TestTiers.measured?(tier, named:)
    t.warning = true
  end
end

{
  "test" => "Run the unit tests, or the files TEST names",
  "test:integration" => "Run the integration tests, or the files TEST names",
  "test:all" => "Run every test, as the gate does, or the files TEST names",
}.each do |name, comment|
  Rake::Task[name].clear_comments
  Rake::Task[name].comment = comment
end

# bin/check's step for the unit tests (tasks/check.rake): it runs them,
# then raises this system's coverage floors to what they cover
# (tasks/coverage_floors.rb), and fails when one moves, since a floor
# that moved only in the working copy holds nothing back. Loading
# SimpleCov loads .simplecov, with the path of the floors.
desc "Run the unit tests, then raise this system's coverage floors to what they cover; fails when one moves, for the commit to record it"
task "coverage:floors" => "test" do
  require "simplecov"
  require_relative "coverage_floors"
  floors = SimpleCov.baseline_file
  moved = CoverageFloors.new(baseline: floors, coverage: File.join(SimpleCov.coverage_path, "coverage.json")).tighten
  next if moved.empty?

  abort "❌ The unit tests cover more of #{moved.join(', ')} than #{floors} records; the floors there rose to it: commit #{floors}"
end
