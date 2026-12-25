# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/linux_stage"
require_relative "../tasks/ruby_builder"

# What RubyBuilder#call does around a recipe: whether to build, what it
# writes beside the archive, and when it reuses what it built. A recipe
# stand-in stages a small Linux ruby, so that no compiler runs.
class RubyBuilderCallTest < Minitest::Test
  DESCRIPTION = "ruby 4.0.0 (2026-12-25 revision 0123456789) [x86_64-linux]"

  # Stages the small Linux ruby of LinuxStage, with the description of
  # its Ruby, and records what the builder asked of it.
  class StagedRecipe
    attr_reader :asked

    def initialize(hosts: %w[x86_64-linux], libxcrypt: false)
      @hosts = hosts
      @libxcrypt = libxcrypt
      @asked = []
    end

    attr_reader :hosts

    def build(stage)
      @asked << :build
      LinuxStage.write(stage, libxcrypt: @libxcrypt)
      File.binwrite(File.join(stage, "lib", "libruby.so.4.1.0"), "#{DESCRIPTION}\0", mode: "a")
    end

    def verify_hardening(_stage)
      @asked << :verify_hardening
    end

    def relink(_stage)
      {}
    end

    def readers
      TestReaders.all
    end
  end

  def setup
    @folder = Dir.mktmpdir("ruby-builder-call")
    @recipe = StagedRecipe.new
    @builder = builder
  end

  def teardown
    FileUtils.rm_rf(@folder)
  end

  def builder(toolchain: { "cc --version" => "cc 14" }, **)
    recipe = @recipe
    LinuxStage.builder("x86_64-linux", @folder, work: File.join(@folder, "work"), host: Outfit::Platform.find("x86_64-linux"), **).tap do |built|
      built.define_singleton_method(:recipe) { recipe }
      built.define_singleton_method(:toolchain) { toolchain }
    end
  end

  def test_a_build_audits_the_ruby_and_publishes_its_archive_notices_sbom_and_key
    out, = capture_io { assert_equal @builder.archive_path, @builder.call }

    assert_match(/^Built #{Regexp.escape(@builder.archive_path)} /, out)
    assert_includes out, "x86_64-linux: building, because ruby-#{@builder.ruby_version}.x86_64_linux.tar.gz is not there\n"
    assert_equal %i[build verify_hardening], @recipe.asked
    work = File.join(@folder, "work")
    assert_equal ["ruby-#{@builder.ruby_version}.x86_64_linux.key.json", *@builder.assets.values].sort,
      Dir.children(work).select { |name| File.file?(File.join(work, name)) }.sort
    assert_equal @builder.key.to_json, File.read(@builder.key_path)
    stage = @builder.stage
    assert_equal "#{DESCRIPTION.delete_suffix(' [x86_64-linux]')}\n", File.read(File.join(stage, Outfit::RubyContents::DESCRIPTION))
    assert_equal File.read(File.join(stage, "notices", "NOTICES.txt")), File.read(File.join(work, @builder.assets.fetch(:notices)))
    assert_equal File.read(File.join(stage, "notices", "sbom.spdx.json")), File.read(File.join(work, @builder.assets.fetch(:sbom)))
  end

  def test_a_build_of_inputs_that_are_unchanged_reuses_the_archive
    capture_io { @builder.call }

    out, = capture_io { assert_equal @builder.archive_path, @builder.call }

    assert_equal "x86_64-linux: reusing #{@builder.archive_path}, built from the inputs it would be built from now\n", out
    assert_equal %i[build verify_hardening], @recipe.asked
  end

  def test_a_build_of_inputs_that_changed_builds_again_and_says_which
    capture_io { @builder.call }
    changed = builder(toolchain: { "cc --version" => "cc 15" })

    out, = capture_io { changed.call }

    assert_includes out, "x86_64-linux: building, because its toolchain changed since it was built\n"
    assert_equal %i[build verify_hardening build verify_hardening], @recipe.asked
  end

  def test_an_opt_in_ruby_is_named_in_what_it_says
    opt_in = builder(opt_in: true)

    out, = capture_io { opt_in.call }

    assert_includes out, "x86_64-linux's opt-in ruby: building, because"
    # Its source bundle comes from the builder's pins, whose files the
    # download cache holds.
    refute_includes out, "Downloading"
  end

  def test_a_ruby_is_built_only_by_a_computer_of_a_platform_its_recipe_names
    @recipe = StagedRecipe.new(hosts: %w[arm64-darwin])
    @builder = builder

    error = assert_raises(RuntimeError) { @builder.call }

    assert_equal "x86_64-linux rubies build on arm64-darwin only; this is x86_64-linux", error.message
    assert_empty @recipe.asked
  end

  def test_a_ruby_that_breaks_the_license_policy_is_never_archived
    @recipe = StagedRecipe.new(libxcrypt: true)

    @builder = builder

    assert_raises(LicenseAudit::Failure) { capture_io { @builder.call } }
    refute_path_exists @builder.archive_path
  end

  # The toolchain's probes run on this computer, so only what they name
  # is known.
  def test_the_toolchain_is_what_the_probes_of_the_platform_report
    toolchain = RubyBuilder.new(platform: Outfit::Platform.find("x86_64-linux")).toolchain

    assert_equal ["cc --version", "rustc --version"], toolchain.keys
  end

  def test_the_key_names_the_platform_and_computer_and_the_ruby_key_names_the_ruby
    key = RubyBuilder.new(platform: Outfit::Platform.find("x86_64-linux"), host: Outfit::Platform.find("x86_64-linux"), opt_in: true)

    assert_includes key.key.to_json, "x86_64-linux's opt-in ruby on x86_64-linux"
    assert_includes key.key.to_json, key.toolchain.keys.first
  end
end
