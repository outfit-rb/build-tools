# frozen_string_literal: true

require "rbconfig"
require_relative "test_helper"
require_relative "support/binaries"

# Which tool reads which format of compiled file, and what a reader does
# when its tool cannot read a file.
class ReadersTest < Minitest::Test
  Readers = Outfit::Binary::Readers

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def test_a_mac_reads_elf_and_mach_o_files_with_objdump
    readers = Readers.local("darwin")

    assert_equal({ elf: "objdump", macho: "objdump" }, readers.commands)
    assert_match(/xcode-select --install/, readers.install)
  end

  def test_linux_reads_elf_files_with_objdump
    %w[linux linux-musl].each do |os|
      readers = Readers.local(os)

      assert_equal({ elf: "objdump" }, readers.commands, os)
      assert_match(/binutils/, readers.install, os)
    end
  end

  def test_windows_reads_pe_files_with_the_readobj_it_is_given
    readers = Readers.local("windows", readobj: "llvm-mingw/bin/llvm-readobj.exe")

    assert_equal({ pe: "llvm-mingw/bin/llvm-readobj.exe" }, readers.commands)
    assert_match(/llvm-mingw/, readers.install)
  end

  def test_windows_with_no_readobj_reads_no_format
    assert_empty Readers.local("windows").commands
  end

  def test_llvm_reads_every_format_with_the_tools_in_its_folder
    readers = Readers.llvm("llvm-mingw/bin")

    assert_equal({ elf: "llvm-mingw/bin/llvm-objdump", macho: "llvm-mingw/bin/llvm-objdump", pe: "llvm-mingw/bin/llvm-readobj" }, readers.commands)
    assert_match(%r{\Allvm-mingw/bin needs LLVM's llvm-objdump and llvm-readobj}, readers.install)
  end

  def test_readers_say_which_formats_they_read
    readers = Readers.new(commands: { elf: "objdump" }, install: "Install it.")

    assert readers.reads?(:elf)
    refute readers.reads?(:pe)
    refute readers.reads?(nil)
  end

  def test_merged_readers_keep_their_own_tools_and_take_the_others_for_the_rest
    own = Readers.new(commands: { elf: "objdump" }, install: "Install it.")
    other = Readers.new(commands: { elf: "llvm-objdump", pe: "llvm-readobj" }, install: "Install LLVM.")
    merged = own.merge(other)

    assert_equal({ elf: "objdump", pe: "llvm-readobj" }, merged.commands)
    assert_equal "Install it.", merged.install
  end

  def test_a_format_no_tool_reads_raises_and_says_how_to_get_one
    readers = Readers.new(commands: {}, install: "Install a tool.")
    error = assert_raises(Outfit::Error) { readers.read(:elf, ["lib/ext.so"]) }

    assert_equal "no tool on this computer reads elf files, such as lib/ext.so. Install a tool.", error.message
  end

  # Ruby stands in for a tool that finds nothing to say: `ruby -p FILE`
  # runs FILE once for each line of its standard input, which is empty.
  def test_a_tool_that_reads_nothing_raises
    script = File.join(@dir, "silent.rb")
    File.write(script, "puts 'never printed'\n")
    readers = Readers.new(commands: { elf: RbConfig.ruby }, install: "Install a tool.")
    error = assert_raises(Outfit::Error) { readers.read(:elf, [script]) }

    assert_match(/\Aruby(\.exe)? could not read #{Regexp.escape(script)}\. Install a tool\.\n\z/, error.message)
  end

  def test_a_tool_that_is_not_on_the_computer_raises_and_says_how_to_get_it
    readers = Readers.new(commands: { elf: File.join(@dir, "no-such-objdump") }, install: "Install a tool.")
    error = assert_raises(Outfit::Error) { readers.read(:elf, [File.join(@dir, "a.so")]) }

    assert_match(/\Areading compiled files needs no-such-objdump(\.exe)?, which could not run \(.+\)\. Install a tool\.\z/, error.message)
  end

  def test_a_file_a_tool_refuses_is_read_as_no_binary_and_the_others_are_read_on
    good = File.join(@dir, "good.so")
    bad = File.join(@dir, "bad.so")
    File.binwrite(good, Binaries.elf(needed: %w[libc.so.6]))
    File.binwrite(bad, "\x7FELF broken")
    found = TestReaders.all.read(:elf, [bad, good])

    assert_equal [good], found.keys
    assert_equal %w[libc.so.6], found.fetch(good).needed
  end

  def test_files_are_read_a_batch_at_a_time
    paths = Array.new(Readers::BATCH + 1) { |index| File.join(@dir, "#{index}.so") }
    paths.each { |path| File.binwrite(path, Binaries.elf(needed: %w[libm.so.6])) }
    found = TestReaders.all.read(:elf, paths)

    assert_equal paths.sort, found.keys.sort
    assert_equal [%w[libm.so.6]], found.values.map(&:needed).uniq
  end
end
