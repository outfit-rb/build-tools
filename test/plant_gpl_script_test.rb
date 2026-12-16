# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/task_script"

# `ruby .github/scripts/plant_gpl.rb PLATFORM TREE`, which
# license-checks.sh runs to learn which extension the license audit has
# to name. The work is GplPlanter's (test/gpl_planter_test.rb); these
# tests show that running the file reaches it, with the words and the
# status a caller reads.
class PlantGplScriptTest < Minitest::Test
  parallelize_me!

  def setup
    @tree = Dir.mktmpdir("plant-gpl-script")
  end

  def teardown
    FileUtils.rm_rf(@tree)
  end

  def test_it_prints_the_path_of_the_extension_it_planted
    FileUtils.mkdir_p([File.join(@tree, "lib/ruby/4.1.0"), File.join(@tree, "lib/ruby/gems/4.1.0/specifications")])

    out, err, status = TaskScript.run("plant_gpl.rb", "x86_64-linux", @tree, folder: ".github/scripts")

    assert_predicate status, :success?, err
    assert_equal "lib/ruby/4.1.0/x86_64-linux/gpl_thing.so\n", out
    assert_path_exists(File.join(@tree, out.chomp))
  end

  def test_it_says_how_it_is_called_when_it_is_given_no_folder
    out, err, status = TaskScript.run("plant_gpl.rb", "x86_64-linux", File.join(@tree, "no-such-folder"), folder: ".github/scripts")

    assert_equal 1, status.exitstatus
    assert_equal "", out
    assert_equal "usage: plant_gpl.rb PLATFORM TREE\n", err
  end
end
