# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/ios_slices"
require_relative "../tasks/ruby_builder"

# The Ruby an iOS ruby's build keeps by the digest of its inputs
# (BuiltRuby) and unpacks again instead of compiling it: which inputs its
# key reads, and what a later build gets back, with no compiler.
class RubyBuilderIOSRubiesTest < Minitest::Test
  SOURCES = {
    "ruby" => { "version" => "4.0.0", "sha256" => "a" * 64 },
    "gmp" => { "version" => "1.0.0" },
    "mobile" => {
      "openssl" => { "version" => "3.0.1" },
      "libyaml" => { "version" => "0.1.1" },
      "libffi" => { "version" => "2.0.0" },
      "ca-certificates" => { "version" => "cacert-2020-01-01" },
      "xcode" => "26.5",
      "ndk" => { "version" => "r1" },
    },
  }.freeze

  TOOLCHAIN = { "xcodebuild -version" => "Xcode 26.5", "xcrun --sdk iphoneos --show-sdk-build-version" => "23F77" }.freeze

  def setup
    @work = Dir.mktmpdir
    @store = File.join(@work, "rubies")
    @toolchain = TOOLCHAIN
  end

  def teardown
    FileUtils.rm_rf(@work)
  end

  def builder(sources = SOURCES, opt_in: false)
    path = File.join(@work, "sources-#{sources.hash}.yml")
    File.write(path, YAML.dump(sources))
    toolchain = @toolchain
    RubyBuilder.new(platform: IosSlices.ruby(*IosSlices::IOS), host: Outfit::Platform.find("arm64-darwin"),
      work: File.join(@work, "runtime"), sources: path, rubies: @store, opt_in:).tap do |builder|
      builder.define_singleton_method(:toolchain) { toolchain }
    end
  end

  def moved(path, value)
    sources = Marshal.load(Marshal.dump(SOURCES))
    *keys, last = path
    keys.reduce(sources) { |hash, key| hash.fetch(key) }[last] = value
    sources
  end

  def test_the_key_follows_the_pins_the_ruby_is_built_from
    key = builder.ruby_key.digest

    refute_equal(key, builder(moved(%w[ruby version], "4.0.1")).ruby_key.digest)
    refute_equal(key, builder(moved(%w[ruby sha256], "b" * 64)).ruby_key.digest)
    refute_equal(key, builder(moved(%w[mobile openssl version], "3.0.2")).ruby_key.digest)
    refute_equal(key, builder(moved(%w[mobile libyaml version], "0.1.2")).ruby_key.digest)
    refute_equal(key, builder(moved(%w[mobile libffi version], "2.0.1")).ruby_key.digest)
  end

  # Only the opt-in ruby's Ruby links GMP, so its pin is only that Ruby's.
  def test_the_key_follows_gmps_pin_for_the_opt_in_rubys_ruby_alone
    moved = moved(%w[gmp version], "1.0.1")

    refute_equal(builder(opt_in: true).ruby_key.digest, builder(moved, opt_in: true).ruby_key.digest)
    assert_equal(builder.ruby_key.digest, builder(moved).ruby_key.digest)
  end

  def test_the_key_leaves_out_pins_the_ruby_is_not_built_from
    key = builder.ruby_key.digest

    assert_equal(key, builder(moved(%w[mobile ca-certificates version], "cacert-2020-02-01")).ruby_key.digest)
    assert_equal(key, builder(moved(%w[mobile ndk version], "r2")).ruby_key.digest)
  end

  def test_the_key_follows_the_toolchain_the_build_runs
    key = builder.ruby_key.digest
    @toolchain = TOOLCHAIN.merge("xcrun --sdk iphoneos --show-sdk-build-version" => "23F78")

    refute_equal(key, builder.ruby_key.digest)
  end

  def test_the_key_is_not_the_desktops
    desktop = RubyBuilder::BuiltRuby.inputs(Outfit::Platform.find("arm64-darwin"))

    assert_same RubyBuilder::BuiltRuby::INPUTS, desktop
    refute_same desktop, RubyBuilder::BuiltRuby.inputs(RubyBuilder.platform("ios"))
    assert_same RubyBuilder::BuiltRuby.inputs(RubyBuilder.platform("ios")), RubyBuilder::BuiltRuby.inputs(RubyBuilder.platform("visionos"))
    assert_equal(*%w[ios visionos].map { |name| RubyBuilder::BuiltRuby.pins(SOURCES, RubyBuilder.platform(name), opt_in: true) })
  end

  # What iOS's Ruby is built from: how it is cross-compiled, the options
  # and patches every phone's Ruby takes, what a builder fetches and runs
  # with, and how OpenSSL is edited.
  READ_BY_THE_BUILD_OF_IOS_RUBY = %w[
    tasks/ruby_builder/ios_cross_build.rb
    tasks/ruby_builder/gmp.rb
    tasks/ruby_builder/mobile.rb
    tasks/ruby_builder/patches.rb
    patches/lib/series.rb
    patches/4.1/series.yml
    patches/4.1/setproctitle-phones.patch
    patches/openssl/3.5/series.yml
    patches/openssl/3.5/portable-ruby-ssl-cert-file.patch
    tasks/ruby_builder/recipe.rb
    tasks/ruby_builder.rb
    tasks/download_cache.rb
    lib/outfit/download.rb
  ].freeze

  # What only packs the XCFramework changes no byte of the Ruby, and a
  # change to it is no reason to compile Ruby again.
  READ_ONLY_BY_THE_PACKING = %w[tasks/ruby_builder/ios.rb inputs/licenses.yml].freeze

  def test_the_key_follows_each_file_the_build_of_ios_ruby_reads_but_not_the_packing
    root = File.join(@work, "checkout")
    inputs = RubyBuilder::BuiltRuby::IOS_INPUTS
    [*inputs.values.flatten, *READ_ONLY_BY_THE_PACKING].each do |glob|
      Dir.glob(glob, base: RubyBuilder::ROOT).each do |file|
        FileUtils.mkdir_p(File.dirname(File.join(root, file)))
        FileUtils.cp(File.join(RubyBuilder::ROOT, file), File.join(root, file))
      end
    end
    digest = -> { RubyBuilder::Key.new(root:, describing: "ruby", toolchain: {}, inputs:, left_out: {}).digest }

    READ_BY_THE_BUILD_OF_IOS_RUBY.each do |file|
      before = digest.call
      File.write(File.join(root, file), "# changed\n", mode: "a")

      refute_equal before, digest.call, "the key leaves out #{file}, which the build of iOS's Ruby reads"
    end
    READ_ONLY_BY_THE_PACKING.each do |file|
      before = digest.call
      File.write(File.join(root, file), "# changed\n", mode: "a")

      assert_equal before, digest.call, "the key follows #{file}, which no byte of iOS's Ruby is made from"
    end
  end

  # A Recipe of the builder whose Ruby's compiling is a fake that leaves
  # what the real one does, with more beside it, and counts how often it
  # ran.
  def ios(builder = self.builder)
    recipe = RubyBuilder::IOS.new(builder:, build_dir: File.join(@work, "build-#{SecureRandom.hex(4)}"))
    recipe.instance_variable_set(:@compiled, 0)
    recipe.define_singleton_method(:compiled) { @compiled }
    recipe.define_singleton_method(:compile_rubies) do
      @compiled += 1
      @archives = {}
      FileUtils.mkdir_p(File.join(ruby_source, "gems"))
      File.write(File.join(ruby_source, "gems", "bundled_gems"), "minitest 5.0\n")
      File.write(File.join(ruby_source, "configure"), "#!/bin/sh")
      @builder.platform.targets.to_h do |target|
        FileUtils.mkdir_p(File.dirname(gmp(target).library))
        File.write(gmp(target).library, "gmp #{target.name}")
        files = {
          File.join(ruby_root(target), "lib", "ruby", "4.1.0", "set.rb") => "set",
          shared_libruby(target) => "dylib #{target.name}",
          File.join(ruby_build(target), "libruby.4.1-static.a") => "static #{target.name}",
          File.join(ruby_build(target), "Makefile") => "all:",
          File.join(ruby_build(target), "ext", "big.o") => "object",
        }
        files.each do |path, text|
          FileUtils.mkdir_p(File.dirname(path))
          File.write(path, text)
        end
        @archives[target] = [File.join(ruby_build(target), "libruby.4.1-static.a")]
        [target, ruby_root(target)]
      end
    end
    recipe
  end

  def rubies(recipe)
    roots = nil
    capture_subprocess_io { roots = recipe.__send__(:rubies) }
    roots
  end

  def test_a_build_compiles_ruby_and_keeps_it_for_the_next
    first = ios
    roots = rubies(first)

    assert_equal 1, first.compiled
    assert_equal %w[arm64-ios arm64-ios-simulator], roots.keys.map(&:name)
    assert_equal 1, Dir.glob(File.join(@store, "ruby-ios-*.tar.gz")).size
  end

  def test_a_later_build_of_the_same_inputs_unpacks_what_the_packing_reads_and_compiles_nothing
    rubies(ios)
    later = ios
    roots = rubies(later)

    assert_equal 0, later.compiled
    assert_equal %w[minitest], later.__send__(:bundled_gems)
    roots.each do |target, root|
      assert_equal "set", File.read(File.join(root, "lib", "ruby", "4.1.0", "set.rb"))
      assert_equal "dylib #{target.name}", File.read(later.__send__(:shared_libruby, target))
      assert_equal [File.join(later.__send__(:ruby_build, target), "libruby.4.1-static.a")], later.instance_variable_get(:@archives).fetch(target)
      assert_equal "static #{target.name}", File.read(later.instance_variable_get(:@archives).fetch(target).first)
    end
  end

  # The packing copies GMP from where its build installed it, so the
  # opt-in ruby's build keeps it with the Ruby that links it.
  def test_a_later_build_of_the_opt_in_ruby_unpacks_its_gmp
    rubies(ios(builder(opt_in: true)))
    later = ios(builder(opt_in: true))
    roots = rubies(later)

    assert_equal 0, later.compiled
    assert_equal ["gmp arm64-ios", "gmp arm64-ios-simulator"], roots.keys.map { |target| File.read(later.__send__(:gmp, target).library) }
  end

  def test_what_only_compiling_reads_is_not_kept
    rubies(ios)
    later = ios
    rubies(later)

    later.instance_variable_get(:@archives).each_key do |target|
      refute_path_exists File.join(later.__send__(:ruby_build, target), "Makefile")
      refute_path_exists File.join(later.__send__(:ruby_build, target), "ext")
      refute_path_exists File.join(later.__send__(:ruby_source), "configure")
    end
  end

  def test_a_build_whose_pins_changed_compiles_ruby_again
    rubies(ios)
    later = ios(builder(moved(%w[mobile openssl version], "3.0.2")))
    rubies(later)

    assert_equal 1, later.compiled
    assert_equal 2, Dir.glob(File.join(@store, "ruby-ios-*.tar.gz")).size
  end

  def test_a_build_whose_toolchain_changed_compiles_ruby_again
    rubies(ios)
    @toolchain = TOOLCHAIN.merge("xcodebuild -version" => "Xcode 26.6")
    later = ios
    rubies(later)

    assert_equal 1, later.compiled
  end
end
