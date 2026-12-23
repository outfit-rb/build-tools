# frozen_string_literal: true

require "json"
require "simplecov"
require "tmpdir"
require_relative "test_helper"

# The results a run of the tests merges into its coverage (.simplecov),
# those of the processes its tests start among them.
class CoverageMergeTest < Minitest::Test
  # SimpleCov otherwise drops a result more than ten minutes old, and a
  # run that takes longer loses what its first processes covered.
  def test_a_result_an_hour_old_counts
    Dir.mktmpdir do |dir|
      entry = { "coverage" => {}, "timestamp" => Time.now.to_i - 3600 }
      File.write(File.join(dir, ".resultset.json"), JSON.generate("an early process" => entry))

      merged = with_coverage_dir(dir) { SimpleCov::ResultMerger.merged_result }

      assert_equal "an early process", merged&.command_name
    end
  end

  private def with_coverage_dir(dir)
    before = SimpleCov.coverage_dir
    SimpleCov.coverage_dir(dir)
    yield
  ensure
    SimpleCov.coverage_dir(before)
  end
end
