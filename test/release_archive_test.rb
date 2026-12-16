# frozen_string_literal: true

require "tmpdir"
require_relative "test_helper"
require_relative "../tasks/release_archive"

# The archive of a ruby unpacks into one top folder, so a folder with
# another name is refused before anything is packed.
class ReleaseArchiveTest < Minitest::Test
  def test_a_folder_that_is_not_named_for_the_top_is_refused
    Dir.mktmpdir do |directory|
      folder = File.join(directory, "ruby-linux")
      Dir.mkdir(folder)
      path = File.join(directory, "ruby.tar.gz")

      error = assert_raises(ArgumentError) { ReleaseArchive.pack(folder, path, top: "ruby") }

      assert_equal "#{folder} is not named ruby", error.message
      refute_path_exists path
    end
  end
end
