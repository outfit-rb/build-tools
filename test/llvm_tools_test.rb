# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/llvm_tools"

# Which of llvm-mingw's files LlvmTools unpacks, and where, asserted on
# the commands it would run: a stand-in runs them, so no archive is
# downloaded or unpacked, and the test runs the same on every system.
class LlvmToolsTest < Minitest::Test
  SHA256 = "AB" * 32

  PIN = { "url" => "https://example.com/llvm-mingw-1-ucrt-ubuntu-x86_64.tar.xz", "sha256" => SHA256, "mirrors" => ["https://mirror.example/a.tar.xz"] }.freeze

  # Stands in for DownloadCache: answers +path+ for the pin it is asked
  # for, and records the request.
  class Downloads
    attr_reader :requests

    def initialize(path)
      @path = path
      @requests = []
    end

    def fetch(url, sha256, mirrors:)
      @requests << [url, sha256, mirrors]
      @path
    end
  end

  # Stands in for Setup's steps: answers a listing with +names+, and for
  # an extraction makes each member it names in the folder it names.
  class Run
    attr_reader :commands

    def initialize(names, fail_on: nil)
      @names = names
      @fail_on = fail_on
      @commands = []
    end

    def call(argv)
      @commands << argv
      return false if @fail_on && argv.include?(@fail_on)

      if argv.include?("-xJf")
        into = argv.fetch(argv.index("-C") + 1)
        argv.drop(argv.index("-C") + 2).each do |member|
          FileUtils.mkdir_p(File.dirname(File.join(into, member)))
          File.write(File.join(into, member), member)
        end
      else
        @names.each { |name| yield "#{name}\n" }
      end
      true
    end
  end

  LINUX = %w[
    llvm-mingw-1-ucrt-ubuntu-x86_64/
    llvm-mingw-1-ucrt-ubuntu-x86_64/bin/clang
    llvm-mingw-1-ucrt-ubuntu-x86_64/bin/llvm-objdump
    llvm-mingw-1-ucrt-ubuntu-x86_64/bin/llvm-readelf
    llvm-mingw-1-ucrt-ubuntu-x86_64/bin/llvm-readobj
    llvm-mingw-1-ucrt-ubuntu-x86_64/lib/libLLVM-23.so
    llvm-mingw-1-ucrt-ubuntu-x86_64/lib/libLLVM.so.23.1
    llvm-mingw-1-ucrt-ubuntu-x86_64/lib/libclang-cpp.so.23.1
    llvm-mingw-1-ucrt-ubuntu-x86_64/x86_64-w64-mingw32/lib/libLLVM.a
  ].freeze

  def setup
    @cache = Dir.mktmpdir("llvm-tools")
  end

  def teardown
    FileUtils.rm_rf(@cache)
  end

  def tools(pin = PIN) = LlvmTools.new(pin:, cache: @cache)

  def test_the_readers_and_the_libllvm_they_load_are_the_members_on_linux_and_macos
    assert_equal %w[bin/llvm-objdump bin/llvm-readobj lib/libLLVM-23.so lib/libLLVM.so.23.1].map { |name| "llvm-mingw-1-ucrt-ubuntu-x86_64/#{name}" },
      tools.members(LINUX, "a.tar.xz")
    assert_equal %w[x/bin/llvm-objdump x/bin/llvm-readobj x/lib/libLLVM.23.1.dylib],
      tools.members(%w[x/bin/llvm-objdump x/bin/llvm-readobj x/lib/libLLVM.23.1.dylib x/lib/liblldb.dylib], "a.tar.xz")
  end

  # 7-Zip on Windows lists a zip file's members with backslashes, and
  # libLLVM there loads LLVM's C++ runtime from beside it.
  def test_on_windows_the_readers_libllvm_and_the_cxx_runtime_are_the_members
    names = %w[
      x\\bin\\clang.exe
      x\\bin\\llvm-objdump.exe
      x\\bin\\llvm-readobj.exe
      x\\bin\\libLLVM-23.dll
      x\\bin\\libc++.dll
      x\\bin\\libunwind.dll
      x\\bin\\libclang-cpp.dll
      x\\python\\bin\\libffi-8.dll
    ]

    assert_equal %w[x\\bin\\llvm-objdump.exe x\\bin\\llvm-readobj.exe x\\bin\\libLLVM-23.dll x\\bin\\libc++.dll x\\bin\\libunwind.dll],
      tools.members(names, "a.zip")
  end

  def test_an_archive_without_both_readers_is_refused
    error = assert_raises(Outfit::Error) { tools.members(LINUX.grep_v(/readobj/), "a.tar.xz") }

    assert_equal "a.tar.xz holds no llvm-readobj", error.message
  end

  def test_a_tarball_is_listed_and_unpacked_with_tar_and_a_zip_file_with_the_pinned_7_zip
    assert_equal ["tar", "-tJf", "a.tar.xz"], tools.list("a.tar.xz")
    assert_equal ["tar", "-xJf", "a.tar.xz", "-C", "/to", "m"], tools.extract("a.tar.xz", "/to", ["m"])
    assert_equal ["mise", "x", "--", "7za", "l", "-ba", "-slt", "a.zip"], tools.list("a.zip")
    assert_equal ["mise", "x", "--", "7za", "x", "-y", "-bd", "-o/to", "a.zip", "m"], tools.extract("a.zip", "/to", ["m"])
  end

  def test_the_folder_is_named_for_the_archives_sha256
    assert_equal File.join(@cache, "llvm-tools", "ab" * 32, "bin"), tools.bin
  end

  def test_install_unpacks_only_the_members_and_renames_the_top_folder_into_place
    downloads = Downloads.new("/downloads/a.tar.xz")
    run = Run.new(LINUX)

    assert tools.install(run, downloads:)
    assert_equal [[PIN.fetch("url"), SHA256, PIN.fetch("mirrors")]], downloads.requests
    assert_equal %w[llvm-objdump llvm-readobj], Dir.children(tools.bin).sort
    assert_equal %w[bin lib], Dir.children(tools.folder).sort
    refute Dir.exist?("#{tools.folder}.part")
    assert tools.installed?
  end

  def test_tools_already_unpacked_are_neither_downloaded_nor_unpacked_again
    FileUtils.mkdir_p(tools.bin)
    downloads = Downloads.new("/downloads/a.tar.xz")
    run = Run.new(LINUX)

    assert tools.install(run, downloads:)
    assert_empty downloads.requests
    assert_empty run.commands
  end

  def test_a_listing_or_an_extraction_that_fails_leaves_no_folder
    refute tools.install(Run.new(LINUX, fail_on: "-tJf"), downloads: Downloads.new("/d/a.tar.xz"))
    refute tools.install(Run.new(LINUX, fail_on: "-xJf"), downloads: Downloads.new("/d/a.tar.xz"))
    refute tools.installed?
    refute Dir.exist?("#{tools.folder}.part")
  end

  def test_an_archive_that_unpacks_into_more_than_one_folder_is_refused
    names = %w[a/bin/llvm-objdump b/bin/llvm-readobj]

    assert_raises(Outfit::Error) { tools.install(Run.new(names), downloads: Downloads.new("/d/a.tar.xz")) }
    refute tools.installed?
  end

  def test_this_computers_tools_come_from_its_platforms_pin
    root = File.expand_path("..", __dir__)
    hosts = YAML.safe_load_file(File.join(root, "inputs", "sources.yml")).dig("llvm-mingw", "hosts")
    { "x86_64-linux" => "x86_64-linux", "arm64-darwin-25" => "arm64-darwin", "x64-mingw-ucrt" => "x64-mingw-ucrt" }.each do |gem_platform, host|
      found = LlvmTools.for_this_computer(root:, env: { "XDG_CACHE_HOME" => @cache }, gem_platform: Gem::Platform.new(gem_platform))

      assert_equal File.join(@cache, "outfit", "llvm-tools", hosts.dig(host, "sha256")), found.folder, gem_platform
    end
  end

  def test_a_platform_with_no_pin_says_so
    error = assert_raises(Outfit::Error) do
      LlvmTools.for_this_computer(env: { "XDG_CACHE_HOME" => @cache }, gem_platform: Gem::Platform.new("x86_64-linux-musl"))
    end

    assert_match(/pins no llvm-mingw for x86_64-linux-musl/, error.message)
  end
end
