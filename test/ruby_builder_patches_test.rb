# frozen_string_literal: true

require "tmpdir"
require_relative "test_helper"
require_relative "../tasks/ruby_builder"

# What stops a build when the patches submodule has no folder for the line
# of the Ruby being built, as a snapshot of a master that has begun a new
# line is, and that a build's patches reach a source inside a checkout.
class RubyBuilderPatchesTest < Minitest::Test
  def test_a_line_with_no_folder_of_patches_stops_the_build_naming_the_version_the_line_and_the_folder
    Dir.mktmpdir do |lines|
      error = assert_raises(RuntimeError) { RubyBuilder::Patches.apply(Dir.mktmpdir, "x86_64-linux", "4.2.0-dev", lines:) }

      assert_equal "Outfit's patches for x86_64-linux do not apply to Ruby 4.2.0-dev: " \
        "the patches have no folder #{File.join(lines, '4.2')} for the line 4.2", error.message
    end
  end

  # Builds unpack Ruby's source inside a checkout, where git apply by
  # itself skips a patch that has a "diff --git" header, and exits 0.
  def test_a_patch_with_a_git_header_reaches_a_source_inside_a_checkout
    Dir.mktmpdir do |checkout|
      assert system({ "GIT_DIR" => nil, "GIT_WORK_TREE" => nil }, "git", "init", "--quiet", checkout)
      line = File.join(checkout, "patches", "9.9")
      source = File.join(checkout, "tmp", "ruby")
      FileUtils.mkdir_p([line, source])
      File.write(File.join(line, "series.yml"), "x86_64-linux:\n  - git\n")
      File.write(File.join(line, "git.patch"), "diff --git a/a.c b/a.c\n--- a/a.c\n+++ b/a.c\n@@ -1 +1 @@\n-one\n+uno\n")
      File.write(File.join(source, "a.c"), "one\n")

      RubyBuilder::Patches.apply(source, "x86_64-linux", "9.9.0", lines: File.dirname(line))

      assert_equal "uno\n", File.read(File.join(source, "a.c"))
    end
  end
end
