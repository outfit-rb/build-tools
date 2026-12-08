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
{
  unit: "test",
  integration: "test:integration",
  all: "test:all",
}.each do |tier, name|
  Minitest::TestTask.create(name) do |t|
    t.test_globs = TestTiers.globs(tier, File.expand_path("..", __dir__), named: ENV.fetch("TEST", nil))
    t.warning = true
  end
end

namespace :test do
  desc "Fetch the gems the integration tests' builds take into tmp/cache, so that no test reaches the internet (tasks/test_gems.rb)"
  task :gems do
    require_relative "test_gems"
    TestGems.new.fetch
  end

  desc "Build again the gems fixtures keep in vendor/cache from test/fixtures/gems, and write their SHA-256s into the fixtures' lockfiles (tasks/fixture_gems.rb)"
  task :fixture_gems do
    require_relative "fixture_gems"
    FixtureGems.refresh
  end
end

# The integration tests take their builds' gems from what rake test:gems
# fetched, so both test tasks that run them fetch first.
%w[test:integration test:all].each { |name| Rake::Task[name].enhance(["test:gems"]) }

{
  "test" => "Run the unit tests, or the files TEST names",
  "test:integration" => "Run the integration tests, or the files TEST names",
  "test:all" => "Run every test, as the gate does, or the files TEST names",
}.each do |name, comment|
  Rake::Task[name].clear_comments
  Rake::Task[name].comment = comment
end
