# frozen_string_literal: true

# What the tests' coverage counts, and what each file is held to
# (CONTRIBUTING.md, "Quality gates": 100% for each file, on every system
# CI tests). SimpleCov reads this file when it loads; rake test and rake
# test:all start it (tasks/test.rake), and SimpleCov fails the run when
# a file falls short.
#
# It counts every Ruby file Outfit runs: the library, the tasks and the
# Rakefile that loads them, bin/check, and the scripts CI's workflows
# run. It leaves out the tests, which do the measuring, and Gemfile and
# Steepfile, which hold settings for Bundler and Steep. Ruby's Coverage
# reads no shell script.
#
# Each system's run counts alone, since code that asks which system it
# is on runs other lines on each, and each system's run has to cover
# every line that system runs. A run merges in the results of the
# processes its tests start (test/support/task_script.rb) and of no
# earlier run. The tests cover
# 100% of a file's lines and branches, or the file has a floor in that
# system's file under test/coverage, at what they already covered; a new
# file has none, so its tests have to cover all of it. SimpleCov fails
# a file that falls below its floor with more lines or branches missed;
# bin/check, once the tests pass, raises each floor to what they now
# cover (tasks/coverage_floors.rb), so floors only rise.
SimpleCov.configure do
  enable_coverage :branch

  # Every result is the run's own, since test/support/task_script.rb
  # removes an earlier run's, so none is too old to count. SimpleCov's
  # default, ten minutes, drops what a longer run's first processes
  # covered.
  merge_timeout 24 * 60 * 60

  # SimpleCov's default skips drop .github, as a hidden folder; the globs
  # of cover list every file counted.
  no_default_skips
  cover "lib/**/*.rb", "tasks/**/*.{rb,rake}", ".github/scripts/*.rb", "bin/check", "Rakefile"

  coverage(:line) { minimum 100, per: :file }
  coverage(:branch) { minimum 100, per: :file }

  system = Gem.win_platform? ? "windows" : Gem::Platform.local.os
  baseline_file "test/coverage/#{system}.yml"

  # The page a person reads, and the JSON bin/check raises the floors from.
  formats :html, :json
end
