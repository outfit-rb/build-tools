# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "../tasks/ruby_builder"

# What RubyBuilder::Hardening reads of a program for the protections its
# kind must have: the text of objdump and llvm-readobj, as it takes it
# from each, and the files it reads them from.
class RubyBuilderHardeningTest < Minitest::Test
  ELF_HEADERS = <<~TEXT
    Program Header:
        PHDR off    0x0000000000000040 vaddr 0x0000000000000040 paddr 0x0000000000000040 align 2**3
         DYNAMIC off    0x0000000000000320 vaddr 0x0000000000002320 paddr 0x0000000000002320 align 2**3
           RELRO off    0x0000000000000320 vaddr 0x0000000000002320 paddr 0x0000000000002320 align 2**0
           STACK off    0x0000000000000000 vaddr 0x0000000000000000 paddr 0x0000000000000000 align 2**64
             filesz 0x0000000000000000 memsz 0x0000000000000000 flags %<stack>s

    Dynamic Section:
      NEEDED               libc.so.6
      %<dynamic>s
  TEXT

  def elf_headers(stack: "rw-", dynamic: "")
    format(ELF_HEADERS, stack:, dynamic:)
  end

  def test_an_elf_file_that_asks_for_every_protection_has_them
    headers = elf_headers(dynamic: "FLAGS_1              0x0000000008000001")
    imports = "0000000000000000      DF *UND*\t0000000000000000  GLIBC_2.4   __stack_chk_fail\n0000000000000000      DF *UND*\t0000000000000000  GLIBC_2.3.4 __memcpy_chk\n"

    assert_equal ["PIE", "RELRO", "BIND_NOW", "non-executable stack", "stack protector", "FORTIFY"], RubyBuilder::Hardening.elf(headers, imports)
  end

  def test_an_elf_file_binds_now_by_its_dynamic_section_in_any_of_three_ways
    ways = ["BIND_NOW             0x0000000000000000", "FLAGS                0x0000000000000008", "FLAGS_1              0x0000000000000001"]

    ways.each do |dynamic|
      assert_includes RubyBuilder::Hardening.elf(elf_headers(dynamic:), ""), "BIND_NOW", dynamic
    end
    refute_includes RubyBuilder::Hardening.elf(elf_headers, ""), "BIND_NOW"
  end

  def test_an_elf_file_with_no_pie_flag_relro_segment_or_stack_that_cannot_run_code_lacks_them
    headers = "Program Header:\n   STACK off    0x0 vaddr 0x0 paddr 0x0 align 2**64\n         filesz 0x0 memsz 0x0 flags rwx\n"

    assert_empty RubyBuilder::Hardening.elf(headers, "")
    assert_empty RubyBuilder::Hardening.elf("Program Header:\n", "")
  end

  def test_a_macho_file_is_pie_by_its_header_and_has_the_symbols_it_imports
    header = "Mach header\n      magic cputype cpusubtype  caps    filetype ncmds sizeofcmds      flags\nMH_MAGIC_64   ARM64        ALL  0x00      EXECUTE    13        832   NOUNDEFS DYLDLINK TWOLEVEL PIE\n"
    listing = "0000000000000000      D  *UND* ___stack_chk_fail\n0000000000000000      D  *UND* ___memcpy_chk\n"

    assert_equal ["PIE", "stack protector", "FORTIFY"], RubyBuilder::Hardening.macho(header, listing)
    assert_empty RubyBuilder::Hardening.macho(header.delete_suffix("PIE\n"), "")
  end

  def test_a_pe_file_has_the_dll_characteristics_its_header_lists
    headers = "  DLLCharacteristics [ (0x4160)\n    IMAGE_DLL_CHARACTERISTICS_DYNAMIC_BASE (0x40)\n    IMAGE_DLL_CHARACTERISTICS_HIGH_ENTROPY_VA (0x20)\n    IMAGE_DLL_CHARACTERISTICS_NX_COMPAT (0x100)\n  ]\n"

    assert_equal %w[DYNAMIC_BASE HIGH_ENTROPY_VA NX_COMPAT], RubyBuilder::Hardening.pe(headers)
  end

  def readers
    Outfit::Binary::Readers.llvm(LlvmTools.for_this_computer.bin)
  end

  def with_program(spec_or_bytes)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "program")
      File.binwrite(path, spec_or_bytes)
      yield path
    end
  end

  def test_the_protections_a_program_lacks_are_read_from_the_file_with_the_tool_of_its_format
    with_program(Binaries.elf(needed: %w[libc.so.6])) do |path|
      assert_equal ["PIE", "BIND_NOW", "stack protector", "FORTIFY"], RubyBuilder::Hardening.new(kind: :glibc, readers:).missing(path)
      assert_equal ["PIE", "BIND_NOW", "stack protector"], RubyBuilder::Hardening.new(kind: :musl, readers:).missing(path)
    end
    with_program(Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib])) do |path|
      assert_equal ["PIE", "stack protector", "FORTIFY"], RubyBuilder::Hardening.new(kind: :darwin, readers:).missing(path)
    end
    with_program(Binaries.pe(needed: %w[KERNEL32.dll])) do |path|
      assert_empty RubyBuilder::Hardening.new(kind: :windows, readers:).missing(path)
    end
  end

  def test_the_files_of_one_program_have_what_any_of_them_has
    Dir.mktmpdir do |dir|
      paths = %w[a b].map { |name| File.join(dir, name) }
      paths.each { |path| File.binwrite(path, Binaries.pe(needed: %w[KERNEL32.dll])) }

      assert_empty RubyBuilder::Hardening.new(kind: :windows, readers:).missing(*paths)
    end
  end

  def test_a_file_that_is_no_compiled_program_is_refused
    with_program("#!/bin/sh\n") do |path|
      error = assert_raises(RuntimeError) { RubyBuilder::Hardening.new(kind: :glibc, readers:).missing(path) }

      assert_equal "#{path} is not a compiled program", error.message
    end
  end

  def test_a_file_that_is_compiled_but_no_program_is_refused
    with_program("!<arch>\nmember") do |path|
      error = assert_raises(RuntimeError) { RubyBuilder::Hardening.new(kind: :glibc, readers:).missing(path) }

      assert_equal "#{path} is a archive file, not a program", error.message
    end
  end

  def test_a_computer_with_no_tool_for_the_format_says_what_to_install
    with_program(Binaries.elf(needed: %w[libc.so.6])) do |path|
      none = Outfit::Binary::Readers.new(commands: {}, install: "Install objdump.")

      error = assert_raises(RuntimeError) { RubyBuilder::Hardening.new(kind: :glibc, readers: none).missing(path) }

      assert_equal "no tool on this computer reads elf files. Install objdump.", error.message
    end
  end

  def test_a_tool_that_fails_is_named_with_what_it_said
    with_program(Binaries.elf(needed: %w[libc.so.6])) do |path|
      failing = Outfit::Binary::Readers.new(commands: { elf: RbConfig.ruby }, install: "")

      error = assert_raises(RuntimeError) { RubyBuilder::Hardening.new(kind: :glibc, readers: failing).missing(path) }

      assert_match(/\A#{Regexp.escape(RbConfig.ruby)} -p #{Regexp.escape(path)} failed: /, error.message)
    end
  end

  def test_a_kind_of_program_that_has_no_protections_listed_is_refused
    error = assert_raises(ArgumentError) { RubyBuilder::Hardening.new(kind: :plan9, readers:) }

    assert_equal "no hardening of plan9", error.message
  end

  def test_checking_programs_passes_when_each_has_what_its_kind_needs_and_names_what_each_lacks_otherwise
    Dir.mktmpdir do |dir|
      good = File.join(dir, "good.exe")
      File.binwrite(good, Binaries.pe(needed: %w[KERNEL32.dll]))
      hardening = RubyBuilder::Hardening.new(kind: :windows, readers:)
      assert_nil hardening.check([good])

      bad = File.join(dir, "bad")
      File.binwrite(bad, Binaries.elf(needed: %w[libc.so.6]))
      elf = RubyBuilder::Hardening.new(kind: :musl, readers:)
      error = assert_raises(RuntimeError) { elf.check([[bad, bad]]) }

      assert_equal "#{bad}, #{bad} lacks PIE, BIND_NOW, stack protector, which musl programs are built with; the compiler or linker did not apply the flags the build passes", error.message
    end
  end
end
