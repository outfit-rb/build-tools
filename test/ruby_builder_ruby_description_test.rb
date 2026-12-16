# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/zip_archive"
require_relative "../tasks/ruby_builder"

# The description of the Ruby in an Android ruby, which its AAR, a zip
# file, holds once for each ABI.
class RubyBuilderRubyDescriptionTest < Minitest::Test
  DESCRIPTION = "ruby 4.1.0preview2 (2026-12-08 master 30054fe83a)"

  def library(abi)
    "\x7FELF\0#{DESCRIPTION} [#{abi}]\0".b
  end

  def with_aar(bytes)
    Dir.mktmpdir do |stage|
      File.binwrite(File.join(stage, RubyBuilder::RubyDescription::AAR), bytes)
      yield stage
    end
  end

  def test_an_android_rubys_description_is_read_from_the_library_of_each_abi_in_its_aar
    aar = ZipArchive.bytes("AndroidManifest.xml" => "<manifest/>\n", "jni/arm64-v8a/libruby.so" => library("aarch64-linux-android"),
      "jni/x86_64/libruby.so" => library("x86_64-linux-android"))

    with_aar(aar) do |stage|
      assert_equal DESCRIPTION, RubyBuilder::RubyDescription.read(stage)
    end
  end

  def test_an_aar_that_unzip_cannot_read_is_refused
    with_aar("not a zip file") do |stage|
      error = nil
      capture_subprocess_io { error = assert_raises(RuntimeError) { RubyBuilder::RubyDescription.read(stage) } }

      assert_equal "unzip could not read jni/*/libruby.so from #{File.join(stage, 'OutfittedRuby.aar')}", error.message
    end
  end

  def test_a_ruby_that_holds_no_ruby_that_describes_itself_is_refused
    Dir.mktmpdir do |stage|
      error = assert_raises(RuntimeError) { RubyBuilder::RubyDescription.read(stage) }

      assert_equal "#{stage} holds no Ruby whose RUBY_DESCRIPTION names it", error.message
    end
  end

  def test_a_ruby_whose_rubies_describe_themselves_differently_is_refused
    Dir.mktmpdir do |stage|
      FileUtils.mkdir_p(File.join(stage, "lib"))
      File.binwrite(File.join(stage, "lib", "libruby.so.4.1.0"), library("x86_64-linux"))
      File.binwrite(File.join(stage, "lib", "libruby.so.4.0.0"), library("x86_64-linux").sub("preview2", "preview1"))

      error = assert_raises(RuntimeError) { RubyBuilder::RubyDescription.read(stage) }

      assert_equal "#{stage} holds Rubies that describe themselves differently: #{DESCRIPTION.sub('preview2', 'preview1')}; #{DESCRIPTION}", error.message
    end
  end
end
