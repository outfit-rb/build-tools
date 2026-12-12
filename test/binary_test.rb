# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"

# What Outfit::Binary reads from compiled files, which LLVM's compiler
# and linker made (Binaries), with the tools of every system (TestReaders).
class BinaryTest < Minitest::Test
  # A reader of every format that answers +binary+ for each file it is
  # handed, for a file whose bytes the test writes by hand.
  class Reader
    def initialize(binary)
      @binary = binary
    end

    def read(_format, paths)
      paths.to_h { |path| [path, @binary] }
    end
  end

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # Writes +bytes+ as the file +name+ of the test's folder, and returns its path.
  def write(name, bytes)
    path = File.join(@dir, name)
    File.binwrite(path, bytes)
    path
  end

  # The Binary that Outfit::Binary.read gives for +bytes+.
  def binary(bytes)
    path = write("file", bytes)
    Outfit::Binary.read([path], readers: TestReaders.all).fetch(path)
  end

  # What a reader found in a bare ELF file, which has no processor yet.
  def found_in_elf
    Outfit::Binary.new(format: :elf, needed: [], rpaths: [], assemblies: [], macos_minimum: nil, macos_sdk: nil, glibc_minimum: nil, subsystem: nil,
      soname: nil, architectures: [])
  end

  # The processors of an ELF file made of +header+ alone, as Outfit::Binary
  # reads them from its header after a reader has read the file.
  def architectures_of(header)
    path = write("header.so", header)
    Outfit::Binary.read([path], readers: Reader.new(found_in_elf)).fetch(path).architectures
  end

  # An ELF header's first 20 bytes: the magic, the class, the byte order
  # (1 for little-endian, 2 for big), padding to the type at byte 16, and
  # the machine at byte 18, written in that byte order.
  def elf_header(order, machine)
    "\x7FELF\x02#{order.chr}\x01".b.ljust(16, "\0") + [2, machine].pack((order == 1) ? "vv" : "nn")
  end

  def test_each_format_is_named_by_the_magic_number_its_files_begin_with
    {
      "\x7FELF\x02\x01" => :elf,
      "!<arch>\nlib.o/" => :archive,
      "\xCF\xFA\xED\xFE\x0C".b => :macho,
      "\xCE\xFA\xED\xFE".b => :macho,
      "\xCA\xFE\xBA\xBE".b => :macho,
      "MZ\x90\x00" => :pe,
    }.each { |bytes, format| assert_equal format, Outfit::Binary.format_of(bytes), bytes.inspect }
  end

  def test_other_bytes_are_no_format
    assert_nil Outfit::Binary.format_of("#!/bin/sh\n")
    assert_nil Outfit::Binary.format_of("")
  end

  def test_an_elf_file_says_what_it_needs_and_where_it_looks
    elf = binary(Binaries.elf(needed: %w[libc.so.6 libxml2.so.2], runpath: "$ORIGIN/../tmp/installdir/lib:/opt/xml/lib"))

    assert_equal :elf, elf.format
    assert_equal %w[libc.so.6 libxml2.so.2], elf.needed
    assert_equal %w[$ORIGIN/../tmp/installdir/lib /opt/xml/lib], elf.rpaths
  end

  def test_an_elf_file_that_names_itself_says_its_soname
    assert_equal "libraylib.so.600", binary(Binaries.elf(needed: %w[libc.so.6], soname: "libraylib.so.600")).soname
  end

  def test_an_elf_file_with_no_soname_or_runpath_has_none
    elf = binary(Binaries.elf(needed: %w[libc.so.6]))

    assert_nil elf.soname
    assert_empty elf.rpaths
  end

  def test_an_elf_file_names_the_newest_glibc_it_needs
    assert_equal "2.34", binary(Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.2.5 GLIBC_2.34 GLIBC_2.17])).glibc_minimum
  end

  def test_an_elf_file_that_needs_no_glibc_names_none
    assert_nil binary(Binaries.elf(needed: %w[libm.so.6])).glibc_minimum
  end

  def test_an_elf_file_is_for_the_processor_its_header_names
    assert_equal ["x86_64"], binary(Binaries.elf(needed: %w[libc.so.6])).architectures
    { "aarch64" => "aarch64", "i386" => "i386", "arm" => "arm" }.each do |cpu, name|
      assert_equal [name], binary(Binaries.elf(needed: %w[libc.so.6 libGLX.so.0], cpu:)).architectures, cpu
    end
  end

  def test_an_elf_file_for_a_big_endian_processor_is_read_in_the_byte_order_its_header_names
    assert_equal ["aarch64"], architectures_of(elf_header(2, 183))
  end

  def test_an_elf_file_for_a_processor_with_no_name_says_its_number
    assert_equal ["e_machine 243"], architectures_of(elf_header(1, 243))
  end

  def test_an_elf_file_cut_off_before_its_header_ends_says_no_processor
    assert_empty architectures_of(elf_header(1, 62).byteslice(0, 19))
  end

  def test_a_mach_o_file_says_what_it_loads_and_the_macos_it_is_for
    macho = binary(Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib @rpath/libffi.dylib]))

    assert_equal :macho, macho.format
    assert_equal %w[/usr/lib/libSystem.B.dylib @rpath/libffi.dylib], macho.needed
    assert_equal ["14.0", "14.0"], [macho.macos_minimum, macho.macos_sdk]
    assert_equal ["aarch64"], macho.architectures
  end

  def test_a_mach_o_file_for_another_processor_says_so
    assert_equal ["x86_64"], binary(Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib /usr/local/opt/libxml2/lib/libxml2.2.dylib], cpu: "x86_64")).architectures
  end

  def test_a_mach_o_dylib_says_its_install_name_and_a_bundle_none
    assert_equal "@rpath/libraylib.600.dylib", binary(Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], install_name: "@rpath/libraylib.600.dylib")).soname
    assert_nil binary(Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib])).soname
  end

  def test_a_mach_o_file_says_where_it_looks_for_dylibs
    assert_equal ["@loader_path/../lib"], binary(Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], rpath: "@loader_path/../lib")).rpaths
    assert_empty binary(Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib])).rpaths
  end

  def test_a_mach_o_file_built_for_a_macos_before_10_14_says_it_by_its_version_minimum
    macho = binary(Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], minos: "10.13", cpu: "x86_64"))

    assert_equal "10.13", macho.macos_minimum
  end

  def test_a_mach_o_file_for_another_system_than_macos_says_no_macos
    macho = binary(Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], platform: "ios"))

    assert_nil macho.macos_minimum
    assert_nil macho.macos_sdk
  end

  def test_a_pe_file_says_what_it_imports_when_it_loads_and_after
    pe = binary(Binaries.pe(needed: %w[KERNEL32.dll], delayed: %w[USER32.dll]))

    assert_equal :pe, pe.format
    assert_equal %w[KERNEL32.dll USER32.dll], pe.needed
    assert_equal ["x86_64"], pe.architectures
  end

  def test_a_pe_file_for_another_processor_says_so
    assert_equal ["aarch64"], binary(Binaries.pe(needed: %w[KERNEL32.dll opengl32.dll glu32.dll], cpu: "aarch64")).architectures
  end

  def test_a_pe_program_says_which_subsystem_it_runs_in
    assert_equal 3, binary(Binaries.pe(needed: %w[KERNEL32.dll], program: "console")).subsystem
    assert_equal 2, binary(Binaries.pe(needed: %w[KERNEL32.dll], program: "windows")).subsystem
  end

  def test_a_pe_file_names_the_assemblies_its_manifest_depends_on
    manifest = <<~XML
      <assembly><dependency><dependentAssembly>
        <assemblyIdentity type="win32" name="Microsoft.VC90.CRT" version="9.0"/>
      </dependentAssembly></dependency><dependency><dependentAssembly><assemblyIdentity name="Microsoft.VC90.CRT"/></dependentAssembly></dependency></assembly>
    XML

    assert_equal %w[Microsoft.VC90.CRT], binary(Binaries.pe(needed: %w[KERNEL32.dll], payload: manifest)).assemblies
    assert_empty binary(Binaries.pe(needed: %w[KERNEL32.dll])).assemblies
  end

  def test_an_archive_is_a_binary_that_needs_nothing_and_is_read_by_no_tool
    path = write("lib.a", "!<arch>\nlib.o/")
    archive = Outfit::Binary.read([path], readers: Outfit::Binary::Readers.new(commands: {}, install: "Install nothing.")).fetch(path)

    assert_equal :archive, archive.format
    assert_equal [[], [], []], [archive.needed, archive.rpaths, archive.architectures]
  end

  def test_files_that_are_not_compiled_code_are_left_out
    paths = [write("script", "#!/bin/sh\n"), write("empty", ""), File.join(@dir, "missing"), @dir]

    assert_empty Outfit::Binary.read(paths, readers: Outfit::Binary::Readers.new(commands: {}, install: "Install nothing."))
  end

  def test_each_file_is_found_by_its_path_in_the_order_the_paths_came
    elf = write("a.so", Binaries.elf(needed: %w[libc.so.6]))
    text = write("b.rb", "puts 1\n")
    macho = write("c.bundle", Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib]))
    pe = write("d.dll", Binaries.pe(needed: %w[KERNEL32.dll]))
    found = Outfit::Binary.read([pe, text, macho, elf], readers: TestReaders.all)

    assert_equal [pe, macho, elf], found.keys
    assert_equal %i[pe macho elf], found.values.map(&:format)
  end

  # A file that is not what its first bytes say is compiled code of a
  # kind no tool can read is not one a build has anything to learn from.
  def test_a_file_that_only_begins_like_compiled_code_is_left_out
    paths = { "\x7FELF broken" => "broken.so", "MZ broken" => "broken.dll" }.map { |bytes, name| write(name, bytes) }

    assert_empty Outfit::Binary.read(paths, readers: TestReaders.all)
  end

  # What llvm-readobj prints for a file that has no PE header to name a
  # subsystem in.
  def test_a_pe_file_with_no_subsystem_says_none
    section = "File: no-header.dll\nFormat: COFF-x86-64\nArch: x86_64\nAddressSize: 64bit\n"

    assert_nil Outfit::Binary::Readobj.binary(section).subsystem
  end
end
