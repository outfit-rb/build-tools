# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/ruby_builder"

# The extension that each desktop ruby's build compiles against a copy of
# the ruby in a folder whose path has a space (RubyBuilder::SpacedExtension),
# with no compiler.
class RubyBuilderSpacedExtensionTest < Minitest::Test
  # Records each command it is asked to run, with whether the ruby it
  # names was there.
  class Builder
    attr_reader :platform, :ran

    def initialize(platform)
      @platform = Outfit::Platform.find(platform)
      @ran = []
    end

    def path(file) = file

    def run(*command, **)
      command.shift if command.first.is_a?(Hash)
      @ran << { command:, there: File.exist?(command.first) }
    end
  end

  def make_ruby(dir, program)
    File.join(dir, "stage", "ruby-x").tap do |stage|
      FileUtils.mkdir_p(File.join(stage, "bin"))
      File.write(File.join(stage, "bin", program), "")
    end
  end

  # The ruby that compiles the extension and loads it is a whole copy of
  # the finished ruby, in a folder whose path has a space, and the finished
  # ruby stays as it was. The copy goes once the extension has loaded.
  def test_the_extension_compiles_and_loads_with_a_copy_of_the_ruby_in_a_folder_with_a_space
    { "arm64-darwin" => "ruby", "x86_64-linux-musl" => "ruby", "x64-mingw-ucrt" => "ruby.exe" }.each do |platform, program|
      Dir.mktmpdir do |dir|
        stage = make_ruby(dir, program)
        builder = Builder.new(platform)
        folder = File.join(dir, "spaced-extension")

        RubyBuilder::SpacedExtension.new(builder:, folder:).check(stage)

        copy = File.join(dir, "spaced-extension ruby", "ruby-x", "bin", program)
        expected = [
          { command: [copy, "extconf.rb"], there: true },
          { command: ["make"], there: false },
          { command: [copy, "-I", ".", "-e", RubyBuilder::SpacedExtension::USE], there: true },
        ]
        assert_equal expected, builder.ran, platform
        assert_path_exists File.join(stage, "bin", program)
        assert_equal %w[spaced-extension stage], Dir.children(dir).sort
        assert_equal %w[extconf.rb spaced.c], Dir.children(folder).sort
      end
    end
  end

  # mkmf's have_func compiles, links, and so reads the ruby's link flags,
  # before a Makefile exists, where the space first breaks a command.
  def test_the_extension_links_a_check_of_mkmfs_before_it_is_compiled
    extconf = RubyBuilder::SpacedExtension::EXTCONF

    assert_operator extconf.index("have_func("), :<, extconf.index("create_makefile(")
  end

  # A macOS or Linux ruby's build compiles the extension in a folder of the
  # build's own.
  def test_a_unix_ruby_build_compiles_the_extension
    Dir.mktmpdir do |dir|
      builder = Builder.new("aarch64-linux")

      RubyBuilder::Linux.new(builder:, build_dir: dir).check_extension(make_ruby(dir, "ruby"))

      assert_path_exists File.join(dir, "spaced-extension", "spaced.c")
      assert_equal File.join(dir, "spaced-extension ruby", "ruby-x", "bin", "ruby"), builder.ran.first.fetch(:command).first
    end
  end
end
