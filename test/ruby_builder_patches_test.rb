# frozen_string_literal: true

require "tmpdir"
require_relative "test_helper"
require_relative "../tasks/ruby_builder"

# What stops a build when the patches submodule has no folder for the line
# of the Ruby being built, as a snapshot of a master that has begun a new
# line is.
class RubyBuilderPatchesTest < Minitest::Test
  def test_a_line_with_no_folder_of_patches_stops_the_build_naming_the_version_the_line_and_the_folder
    Dir.mktmpdir do |lines|
      error = assert_raises(RuntimeError) { RubyBuilder::Patches.apply(Dir.mktmpdir, "x86_64-linux", "4.2.0-dev", lines:) }

      assert_equal "Outfit's patches for x86_64-linux do not apply to Ruby 4.2.0-dev: " \
        "the patches have no folder #{File.join(lines, '4.2')} for the line 4.2", error.message
    end
  end
end
