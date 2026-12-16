# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/ruby_builder"

# The parts of a musl ruby's build that need no musl (RubyBuilder::Musl).
class RubyBuilderMuslTest < Minitest::Test
  # Records the commands it is asked to run, and answers readelf with a
  # bin/ruby that needs only libruby.
  class Builder
    attr_reader :ran, :platform

    def initialize(opt_in: false)
      @platform = Outfit::Platform.find("x86_64-linux-musl")
      @ran = []
      @opt_in = opt_in
    end

    def opt_in? = @opt_in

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

  # An opt-in musl ruby whose map lists GMP links it, and its libruby
  # finds GMP beside it by its own RUNPATH, which musl's dynamic linker
  # reads for the libraries libruby needs.
  def test_an_opt_in_rubys_libruby_finds_gmp_beside_it
    Dir.mktmpdir do |stage|
      FileUtils.mkdir_p(File.join(stage, "lib"))
      FileUtils.touch(File.join(stage, "lib", "libruby.so.4.1.0"))
      File.symlink("libruby.so.4.1.0", File.join(stage, "lib", "libruby.so"))
      builder = Builder.new(opt_in: true)
      builder.define_singleton_method(:sources) { YAML.safe_load_file(File.join(RubyBuilder::ROOT, "inputs", "sources.yml")) }
      musl = RubyBuilder::Musl.new(builder:, build_dir: stage)

      musl.finish(stage)

      assert_includes builder.ran, ["patchelf", "--set-rpath", "$ORIGIN", File.join(stage, "lib", "libruby.so.4.1.0")]
      refute_includes musl.ruby_build.configure_options("/prefix", "/deps"), "--without-gmp"
      default = Builder.new
      default.define_singleton_method(:sources) { YAML.safe_load_file(File.join(RubyBuilder::ROOT, "inputs", "sources.yml")) }
      assert_includes RubyBuilder::Musl.new(builder: default, build_dir: stage).ruby_build.configure_options("/prefix", "/deps"), "--without-gmp"
    end
  end

  # What a musl ruby's programs may load is musl's own C library and the
  # ruby's libruby and GMP: any other library is one a musl Linux may not
  # have.
  def test_a_program_that_needs_a_library_a_musl_linux_may_lack_is_refused
    builder = Builder.new
    builder.define_singleton_method(:capture) do |*|
      " 0x0000000000000001 (NEEDED)             Shared library: [libruby.so.4.1]\n 0x0000000000000001 (NEEDED)             Shared library: [libxml2.so.2]\n"
    end

    error = assert_raises(RuntimeError) { RubyBuilder::Musl.new(builder:, build_dir: "work").__send__(:check_dynamic_section, "bin/ruby") }

    assert_equal "bin/ruby needs libraries a musl Linux does not have: libxml2.so.2", error.message
  end

  # Ruby builds from source in its own build folder, and gems compile
  # against the libraries built in the folder beside it.
  def test_a_default_ruby_is_built_without_gmp_and_its_gem_libraries_are_in_the_deps_folder
    musl = RubyBuilder::Musl.new(builder: Builder.new, build_dir: "work")
    musl.define_singleton_method(:ruby_build) { Struct.new(:call).new("/prefix") }
    musl.define_singleton_method(:gmp) { raise "built GMP" }

    assert_equal "/prefix", musl.__send__(:unpack_ruby)
    assert_equal File.join("work", "deps"), musl.__send__(:gem_libraries)
  end

  # Series applies the patches with git, which the Alpine image the musl
  # rubies are built in lacks, so the build's packages include it.
  def test_the_alpine_build_installs_git_to_apply_the_patches
    script = File.read(File.join(RubyBuilder::ROOT, ".github", "scripts", "alpine-packages.sh"))

    assert_includes script[/^\s+build\) names="([^"]*)"/, 1].split, "git"
  end
end
