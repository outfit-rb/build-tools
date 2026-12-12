# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/ruby_builder"

# The parts of a musl ruby's build that need no musl (RubyBuilder::Musl).
class RubyBuilderMuslTest < Minitest::Test
  # Records the commands it is asked to run, and answers readelf with a
  # bin/ruby that needs only libruby.
  class Builder
    attr_reader :ran, :platform

    def initialize
      @platform = Outfit::Platform.find("x86_64-linux-musl")
      @ran = []
    end

    def run(*command, **)
      @ran << command
    end

    def capture(*command)
      @ran << command
      " 0x0000000000000001 (NEEDED)             Shared library: [libruby.so.4.1]\n"
    end
  end

  EXTENSIONS = {
    "lib/ruby/4.1.0+8/x86_64-linux-musl/openssl.so" => "$ORIGIN/../../..",
    "lib/ruby/4.1.0+8/x86_64-linux-musl/digest/sha2.so" => "$ORIGIN/../../../..",
    "lib/ruby/gems/4.1.0+8/extensions/x86_64-linux-musl/4.1.0+8/racc-1.8.1/racc/cparse.so" => "$ORIGIN/../../../../../../../..",
  }.freeze

  # musl's dynamic linker finds a library an extension needs by its name
  # along the extension's RUNPATH, and not among the libraries a program
  # loaded by their paths, so each extension's RUNPATH is the ruby's lib
  # from the extension's own folder, and names no folder of the build.
  def test_each_extension_finds_libruby_in_the_rubys_lib_from_its_folder
    Dir.mktmpdir do |stage|
      [*EXTENSIONS.keys, "bin/ruby"].each do |file|
        FileUtils.mkdir_p(File.dirname(File.join(stage, file)))
        FileUtils.touch(File.join(stage, file))
      end
      builder = Builder.new

      RubyBuilder::Musl.new(builder:, build_dir: stage).finish(stage)

      runpaths = builder.ran.select { |command| command.first == "patchelf" }
        .to_h { |command| [command.last.delete_prefix("#{stage}/"), command[1..-2]] }
      assert_equal EXTENSIONS.transform_values { |runpath| ["--set-rpath", runpath] }, runpaths
    end
  end

  # The musl Ruby takes its platform's series of Outfit's patches, as
  # every other platform's Ruby does.
  def test_ruby_takes_its_platforms_series_of_patches
    builder = Builder.new
    builder.define_singleton_method(:sources) { YAML.safe_load_file(File.join(RubyBuilder::ROOT, "inputs", "sources.yml")) }

    assert_equal "x86_64-linux-musl", RubyBuilder::Musl.new(builder:, build_dir: "work").ruby_build.instance_variable_get(:@series)
  end

  # Series applies the patches with git, which the Alpine image the musl
  # rubies are built in lacks, so the build's packages include it.
  def test_the_alpine_build_installs_git_to_apply_the_patches
    script = File.read(File.join(RubyBuilder::ROOT, ".github", "scripts", "alpine-packages.sh"))

    assert_includes script[/^\s+build\) names="([^"]*)"/, 1].split, "git"
  end
end
