# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/test_tiers"

# Which test files each tier runs, and which runs measure coverage.
class TestTiersTest < Minitest::Test
  def in_tests(*paths)
    Dir.mktmpdir do |root|
      paths.each do |path|
        FileUtils.mkdir_p(File.join(root, File.dirname(path)))
        File.write(File.join(root, path), "")
      end
      yield root
    end
  end

  def test_the_integration_tier_is_the_tests_under_test_integration_and_the_unit_tier_every_other
    in_tests("test/b_test.rb", "test/a_test.rb", "test/integration/c_test.rb", "test/support/d.rb") do |root|
      assert_equal %w[test/a_test.rb test/b_test.rb], TestTiers.files(:unit, root)
      assert_equal %w[test/integration/c_test.rb], TestTiers.files(:integration, root)
      assert_equal %w[test/a_test.rb test/b_test.rb test/integration/c_test.rb], TestTiers.files(:all, root)
    end
  end

  def test_named_files_run_in_place_of_the_tier
    in_tests("test/a_test.rb", "test/integration/c_test.rb") do |root|
      assert_equal %w[test/integration/c_test.rb test/x_test.rb], TestTiers.globs(:unit, root, named: "test/integration/c_test.rb,test/x_test.rb")
      assert_equal %w[test/a_test.rb], TestTiers.globs(:unit, root, named: "")
      assert_equal %w[test/a_test.rb], TestTiers.globs(:unit, root)
    end
  end

  def test_a_whole_run_of_the_unit_tests_measures_coverage
    assert TestTiers.measured?(:unit)
    assert TestTiers.measured?(:all, named: "")
  end

  def test_a_run_of_named_files_or_of_the_integration_tier_alone_measures_nothing
    refute TestTiers.measured?(:unit, named: "test/a_test.rb")
    refute TestTiers.measured?(:all, named: "test/a_test.rb")
    refute TestTiers.measured?(:integration)
  end
end
