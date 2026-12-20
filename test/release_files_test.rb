# frozen_string_literal: true

require "stringio"
require "tmpdir"
require_relative "test_helper"
require_relative "../tasks/release_files"

# CI gathers every platform's files into one folder for Cutter to
# publish, and the check passes that folder only when it holds exactly
# the files a release publishes: a platform whose job uploaded nothing,
# or a stray file, stops the release.
class ReleaseFilesTest < Minitest::Test
  EXPECTED = {
    "ios" => %w[ruby-4.0.0.ios.tar.gz],
    "arm64-darwin" => %w[ruby-4.0.0.macos.spdx.json ruby-4.0.0.macos.tar.gz],
  }.freeze
  FILES = EXPECTED.values.flatten.freeze

  def test_a_folder_of_exactly_the_releases_files_passes
    in_folder(*FILES) do |folder|
      assert_empty ReleaseFiles.problems(folder, EXPECTED)
    end
  end

  def test_names_each_file_missing_and_each_file_left_over
    in_folder("ruby-4.0.0.macos.tar.gz", "ruby-4.0.0.macos.tar.gz.key.json", "ruby-4.0.0.ios.tar.gz") do |folder|
      assert_equal ["missing: ruby-4.0.0.macos.spdx.json", "not a release file: ruby-4.0.0.macos.tar.gz.key.json"],
        ReleaseFiles.problems(folder, EXPECTED)
    end
  end

  def test_a_folder_inside_is_left_over
    in_folder(*FILES) do |folder|
      Dir.mkdir(File.join(folder, "ruby-macos"))

      assert_equal ["not a release file: ruby-macos"], ReleaseFiles.problems(folder, EXPECTED)
    end
  end

  # With --each, a caller's release holds the ruby of each platform
  # whose job built and checked it, so a platform whose job uploaded
  # none of its files is left out, but one that uploaded only some of
  # them still stops the release.
  def test_each_platform_may_be_left_out_whole
    in_folder(*EXPECTED.fetch("arm64-darwin")) do |folder|
      assert_empty ReleaseFiles.problems(folder, EXPECTED, each: true)
      assert_equal ["arm64-darwin"], ReleaseFiles.held(folder, EXPECTED)
    end
  end

  def test_each_platform_left_out_in_part_is_missing_its_files
    in_folder("ruby-4.0.0.macos.tar.gz", "ruby-4.0.0.macos.tar.gz.key.json") do |folder|
      assert_equal ["missing: ruby-4.0.0.macos.spdx.json", "not a release file: ruby-4.0.0.macos.tar.gz.key.json"],
        ReleaseFiles.problems(folder, EXPECTED, each: true)
      assert_empty ReleaseFiles.held(folder, EXPECTED)
    end
  end

  def test_each_platform_left_out_leaves_no_release
    in_folder do |folder|
      assert_equal ["no platform's files"], ReleaseFiles.problems(folder, EXPECTED, each: true)
    end
  end

  def test_the_command_with_each_names_the_platforms_it_holds_and_those_it_leaves_out
    in_folder(*EXPECTED.fetch("ios")) do |folder|
      out = StringIO.new

      assert_equal 0, ReleaseFiles.main(["--each", folder], expected: EXPECTED, out:, err: StringIO.new)
      assert_equal "#{folder} holds the files a release publishes for ios, and none for arm64-darwin\n", out.string
    end
  end

  def test_the_command_with_each_leaves_nothing_out_when_every_platform_is_held
    in_folder(*FILES) do |folder|
      out = StringIO.new

      assert_equal 0, ReleaseFiles.main(["--each", folder], expected: EXPECTED, out:, err: StringIO.new)
      assert_equal "#{folder} holds the files a release publishes for ios, arm64-darwin\n", out.string
    end
  end

  def test_the_files_a_release_publishes_are_every_rubys_assets
    assert_equal RubyBuilder.platform_assets, ReleaseFiles.expected
  end

  def test_the_command_says_how_many_files_it_checked
    in_folder(*FILES) do |folder|
      out = StringIO.new

      assert_equal 0, ReleaseFiles.main([folder], expected: EXPECTED, out:, err: StringIO.new)
      assert_equal "#{folder} holds the 3 files a release publishes\n", out.string
    end
  end

  def test_the_command_fails_with_each_problem
    in_folder("ruby-4.0.0.ios.tar.gz") do |folder|
      err = StringIO.new

      assert_equal 1, ReleaseFiles.main([folder], expected: EXPECTED, out: StringIO.new, err:)
      assert_equal <<~TEXT, err.string
        #{folder} doesn't hold the files a release publishes:
          missing: ruby-4.0.0.macos.spdx.json
          missing: ruby-4.0.0.macos.tar.gz
      TEXT
    end
  end

  def test_the_command_takes_one_folder
    err = StringIO.new

    assert_equal 2, ReleaseFiles.main([], expected: EXPECTED, out: StringIO.new, err:)
    assert_equal "usage: ruby tasks/release_files.rb [--each] FOLDER\n", err.string
  end

  private def in_folder(*names)
    Dir.mktmpdir do |folder|
      names.each { |name| File.write(File.join(folder, name), "") }
      yield folder
    end
  end
end
