# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "../tasks/ruby_builder"

# What each recipe says of its ruby before it builds anything: the kind of
# program it ships, which of its files are the programs, the tools it
# reads them with, and how it unpacks the toolchain a Windows build needs.
class RubyBuilderRecipesTest < Minitest::Test
  # Answers what a recipe asks of its builder where nothing is built: each
  # command it runs is kept, and each tool is found where +tools+ puts it.
  class Builder
    attr_reader :ran, :sources, :platform, :host

    def initialize(platform: "x64-mingw-ucrt", host: platform, tools: {}, sources: {})
      @platform = Outfit::Platform.find(platform)
      @host = Outfit::Platform.find(host)
      @tools = tools
      @sources = sources
      @ran = []
    end

    def opt_in? = false
    def fetch(url, _sha256) = File.basename(url)
    def which(*names) = @tools.values_at(*names).compact.first

    def run(*command, **)
      @ran << command
    end
  end

  def recipe(name, **)
    RubyBuilder.new(platform: RubyBuilder.platform(name), **).recipe
  end

  def test_each_desktop_recipe_names_the_kind_of_program_its_ruby_ships
    kinds = %w[x86_64-linux x86_64-linux-musl arm64-darwin x64-mingw-ucrt].to_h { |name| [name, recipe(name).hardening_kind] }

    assert_equal({ "x86_64-linux" => :glibc, "x86_64-linux-musl" => :musl, "arm64-darwin" => :darwin, "x64-mingw-ucrt" => :windows }, kinds)
  end

  def test_a_phones_ruby_ships_no_program_to_check_and_nothing_to_link_again
    %w[ios android].each do |name|
      phone = recipe(name)

      assert_nil phone.hardening_kind, name
      assert_empty phone.programs("stage"), name
      assert_empty phone.relink("stage"), name
      assert_nil phone.verify_hardening("stage"), name
    end
  end

  def test_the_files_a_recipe_reads_its_ruby_with_are_the_audits_unless_it_says_others
    assert_equal LicenseAudit.readers, recipe("arm64-darwin").readers
  end

  def test_a_unix_rubys_program_is_bin_ruby_with_the_libruby_it_loads_and_not_a_link_to_it
    Dir.mktmpdir do |stage|
      %w[bin/ruby lib/libruby.so.4.1.0 lib/libruby.4.1.dylib lib/libyaml.a].each do |file|
        FileUtils.mkdir_p(File.dirname(File.join(stage, file)))
        File.write(File.join(stage, file), "")
      end
      File.symlink("libruby.so.4.1.0", File.join(stage, "lib", "libruby.so.4.1"))

      assert_equal [[File.join(stage, "bin", "ruby"), File.join(stage, "lib", "libruby.4.1.dylib"), File.join(stage, "lib", "libruby.so.4.1.0")]],
        recipe("x86_64-linux").programs(stage).map { |program| [program.first, *program.drop(1).sort] }
    end
  end

  def test_a_windows_rubys_programs_are_its_console_and_gui_programs
    assert_equal [File.join("stage", "bin", "ruby.exe"), File.join("stage", "bin", "rubyw.exe")], recipe("x64-mingw-ucrt").programs("stage")
  end

  def test_a_recipe_that_ships_programs_fails_when_one_lacks_what_its_kind_needs
    Dir.mktmpdir do |stage|
      FileUtils.mkdir_p(File.join(stage, "bin"))
      %w[ruby.exe rubyw.exe].each { |name| File.binwrite(File.join(stage, "bin", name), Binaries.pe(needed: %w[KERNEL32.dll])) }
      windows = recipe("x64-mingw-ucrt")
      readers = Outfit::Binary::Readers.llvm(LlvmTools.for_this_computer.bin)
      windows.define_singleton_method(:readers) { readers }

      assert_nil windows.verify_hardening(stage)

      File.binwrite(File.join(stage, "bin", "rubyw.exe"), Binaries.elf(needed: %w[libc.so.6]))
      assert_raises(RuntimeError) { windows.verify_hardening(stage) }
    end
  end

  def test_a_windows_build_reads_a_rubys_files_with_the_llvm_tools_of_its_toolchain
    windows = RubyBuilder::Windows.new(builder: Builder.new, build_dir: "build")
    windows.define_singleton_method(:unpack_toolchain) { "llvm-mingw" }

    assert_equal Outfit::Binary::Readers.llvm(File.join("llvm-mingw", "bin")), windows.readers
    assert_same windows.__send__(:toolchain), windows.__send__(:toolchain)
  end

  def toolchain_sources(url)
    { "llvm-mingw" => { "hosts" => { "x86_64-linux" => { "url" => url, "sha256" => "0" * 64 } } } }
  end

  def test_llvm_mingws_unix_release_is_a_tarball_unpacked_as_the_toolchain
    Dir.mktmpdir do |dir|
      builder = Builder.new(host: "x86_64-linux", sources: toolchain_sources("https://example.com/llvm-mingw-ucrt-x86_64.tar.xz"))

      toolchain = RubyBuilder::Windows.new(builder:, build_dir: dir).__send__(:unpack_toolchain)

      assert_equal File.join(dir, "llvm-mingw"), toolchain
      assert_equal [["tar", "-xJf", "llvm-mingw-ucrt-x86_64.tar.xz", "-C", toolchain, "--strip-components=1"]], builder.ran
    end
  end

  # What a Windows runner has differs from what a Mac does, so the zip's
  # unpacker is the first of 7-Zip's programs, else bsdtar, else none.
  def test_a_zip_is_unpacked_by_7_zip_if_the_computer_has_it_and_otherwise_by_bsdtar
    Dir.mktmpdir do |dir|
      seven = Builder.new(tools: { "7z" => "/tools/7z" })
      RubyBuilder::Windows.new(builder: seven, build_dir: dir).__send__(:extract_7z, "a.zip", "into")
      assert_equal [["/tools/7z", "x", "-y", "-bd", "-ointo", "a.zip"]], seven.ran

      bsd = Builder.new(tools: { "bsdtar" => "/tools/bsdtar" })
      RubyBuilder::Windows.new(builder: bsd, build_dir: dir).__send__(:extract_7z, "a.zip", "into")
      assert_equal [["/tools/bsdtar", "-xf", "a.zip", "-C", "into"]], bsd.ran

      error = assert_raises(RuntimeError) { RubyBuilder::Windows.new(builder: Builder.new, build_dir: dir).__send__(:extract_7z, "a.zip", "into") }
      assert_equal "unpacking a.zip needs 7z or bsdtar on PATH", error.message
    end
  end

  def test_a_zip_with_more_than_one_top_folder_is_refused
    Dir.mktmpdir do |dir|
      windows = RubyBuilder::Windows.new(builder: Builder.new, build_dir: dir)
      windows.define_singleton_method(:extract_7z) { |_archive, into| %w[a b].each { |name| FileUtils.mkdir_p(File.join(into, name)) } }

      error = assert_raises(RuntimeError) { windows.__send__(:unpack_zip_folder, "a.zip", File.join(dir, "llvm-mingw")) }

      assert_match(/\Aa\.zip does not hold one folder: /, error.message)
    end
  end
end
