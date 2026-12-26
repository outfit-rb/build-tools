# frozen_string_literal: true

require "digest"

# Compiled files for the tests, each a real shared object, bundle, or
# DLL that LLVM's compiler and linker made (test/fixtures/binaries/
# build.rb), so the tools Outfit reads them with (Outfit::Binary) read
# them as they read any compiler's output. Each names the libraries a
# test asks for, and a test's payload, such as a version string a
# license audit looks for, follows the file's last byte, where every
# format's tools ignore it, as they ignore an installer's data appended
# to a program.
#
# Each file is kept as base64 text, NAME.base64 (RFC 2045's encoding,
# Ruby's pack("m")), and decoded here, so that no checkout holds a
# compiled file that a scanner or signing tool might take for a real
# one. Each file's provenance is build.rb, run with the
# llvm-mingw that inputs/sources.yml pins, and its licence is REUSE.toml's
# for test/fixtures/binaries.
module Binaries
  # Where the files are.
  DIR = File.expand_path("../fixtures/binaries", __dir__)

  # Every file the tests use, as what build.rb makes it from: its format
  # and the libraries it needs, the processor it is for when that is not
  # its format's usual one (CPUS), and for ELF the glibc symbol versions it
  # needs, the SONAME it gives itself and its RUNPATH, if any, for Mach-O the platform
  # and oldest version it is built for and, for a dylib rather than a
  # bundle, its install name, and the rpath it searches,
  # for PE the DLLs it delay-loads and whether it is a console or a GUI
  # program rather than a DLL.
  CATALOG = [
    { format: "elf", needed: %w[libc.so.6] },
    { format: "elf", needed: [] },
    { format: "elf", needed: %w[libcrypt.so.2 libm.so.6 libc.so.6 ld-linux-x86-64.so.2] },
    { format: "elf", needed: %w[libcrypt.so.2 libc.so.6] },
    { format: "elf", needed: %w[libc.so.6 libcrypt.so.2] },
    { format: "elf", needed: %w[libreadline.so.8 libc.so.6] },
    { format: "elf", needed: %w[liblog.so libz.so libdl.so libm.so libc.so] },
    { format: "elf", needed: %w[libc.so libSDL3.so] },
    { format: "elf", needed: %w[libc.so] },
    { format: "elf", needed: %w[libc.so.6 libxml2.so.2] },
    { format: "elf", needed: %w[libc.so.6 libcrypt.so.2 libxml2.so.2 libown.so] },
    { format: "elf", needed: %w[libm.so.6] },
    { format: "elf", needed: %w[libz.so.1 libstdc++.so.6 ld-linux-x86-64.so.2] },
    { format: "elf", needed: %w[libc.so.6], versions: %w[GLIBC_2.2.5 GLIBC_2.34 GLIBC_2.17] },
    { format: "elf", needed: %w[libc.so.6], versions: %w[GLIBC_2.2.5 GLIBC_2.41] },
    { format: "elf", needed: %w[libc.so.6], versions: %w[GLIBC_2.34] },
    { format: "elf", needed: %w[libc.so.6], versions: %w[GLIBC_2.99] },
    { format: "macho", needed: %w[/usr/lib/libSystem.B.dylib] },
    { format: "macho", needed: %w[/usr/lib/libSystem.B.dylib @rpath/libffi.dylib] },
    {
format: "macho",
needed: [
  "/usr/lib/libSystem.B.dylib",
  "/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation",
  "@loader_path/../ports/libpq.5.dylib",
  "/opt/homebrew/opt/libxml2/lib/libxml2.2.dylib",
    ],
},
    { format: "macho", needed: %w[/usr/lib/libz.1.dylib] },
    { format: "macho", needed: [], minos: "14.0" },
    { format: "macho", needed: [], minos: "15.0" },
    { format: "macho", needed: [], minos: "27.0" },
    { format: "macho", needed: [], minos: "27.1" },
    { format: "macho", needed: %w[/usr/lib/libSystem.B.dylib], platform: "ios" },
    { format: "elf", needed: %w[libc.so.6], soname: "libraylib.so.600" },
    { format: "elf", needed: %w[libraylib.so.600 libc.so.6] },
    { format: "macho", needed: %w[/usr/lib/libSystem.B.dylib], install_name: "@rpath/libraylib.600.dylib" },
    { format: "macho", needed: %w[/usr/lib/libSystem.B.dylib @rpath/libraylib.600.dylib] },
    { format: "macho", needed: %w[/usr/lib/libSystem.B.dylib], install_name: "@loader_path/libraylib.600.dylib" },
    { format: "macho", needed: %w[/usr/lib/libSystem.B.dylib @loader_path/libraylib.600.dylib] },
    { format: "pe", needed: %w[libgmp-10.dll KERNEL32.dll] },
    { format: "pe", needed: %w[KERNEL32.dll] },
    { format: "pe", needed: %w[x64-ucrt-ruby400.dll KERNEL32.dll api-ms-win-crt-heap-l1-1-0.dll libxml2-16.dll] },
    { format: "pe", needed: %w[x64-ucrt-ruby340.dll libother.dll] },
    {
      format: "pe",
      needed: %w[
        x64-ucrt-ruby400.dll
        dwmapi.dll
        IMM32.dll
        SETUPAPI.dll
        cfgmgr32.dll
        HID.dll
        d3d9.dll
        d3d11.dll
        dxgi.dll
        DINPUT8.dll
        DSOUND.dll
        OpenAL32.dll
      ],
    },
    { format: "pe", needed: %w[KERNEL32.dll AVRT.dll ole32.dll WINMM.dll] },
    { format: "pe", needed: %w[KERNEL32.dll], delayed: %w[USER32.dll] },
    { format: "pe", needed: %w[KERNEL32.dll], program: "console" },
    { format: "pe", needed: %w[KERNEL32.dll], program: "windows" },
    { format: "pe", needed: %w[d2d1.dll DWrite.dll msvcrt.dll WINDOWSCODECS.dll MSVCP140.dll VCRUNTIME140.dll VCRUNTIME140_1.dll] },
    { format: "pe", needed: %w[MSVCP140.dll KERNEL32.dll] },
    { format: "pe", needed: %w[VCRUNTIME140.dll VCRUNTIME140_1.dll KERNEL32.dll api-ms-win-crt-runtime-l1-1-0.dll] },
    { format: "elf", cpu: "aarch64", needed: %w[libc.so.6 libGLX.so.0] },
    { format: "elf", cpu: "i386", needed: %w[libc.so.6 libGLX.so.0] },
    { format: "elf", cpu: "arm", needed: %w[libc.so.6 libGLX.so.0] },
    { format: "macho", cpu: "x86_64", needed: %w[/usr/lib/libSystem.B.dylib /usr/local/opt/libxml2/lib/libxml2.2.dylib] },
    { format: "pe", cpu: "aarch64", needed: %w[KERNEL32.dll libxml2-16.dll] },
    { format: "pe", cpu: "aarch64", needed: %w[KERNEL32.dll opengl32.dll glu32.dll] },
    { format: "elf", cpu: "aarch64", needed: %w[libc.so.6], versions: %w[GLIBC_2.17 GLIBC_2.41] },
    { format: "macho", cpu: "x86_64", needed: [], minos: "15.0" },
    { format: "elf", cpu: "aarch64", needed: %w[libz.so.1 libc.so.6] },
    { format: "elf", needed: %w[libc.so.6 libxml2.so.2 libpq.so.5 libyaml-0.so.2] },
    { format: "elf", needed: %w[libc.so.6 libxml2.so.2 libpq.so.5] },
    { format: "elf", needed: %w[libc.so.6 libpq.so.5] },
    { format: "elf", needed: %w[libc.so.6 libxml2.so.2 libSDL3.so] },
    { format: "pe", needed: %w[KERNEL32.dll libxml2-16.dll libgmp-10.dll] },
    { format: "pe", needed: %w[KERNEL32.dll MSVCP140.dll VCRUNTIME140.dll libgmp-10.dll] },
    { format: "elf", needed: %w[libc.so.6 libxml2.so.2], runpath: "$ORIGIN/../tmp/installdir/lib:/opt/xml/lib" },
    { format: "macho", needed: %w[/usr/lib/libSystem.B.dylib], rpath: "@loader_path/../lib" },
    { format: "macho", cpu: "x86_64", needed: %w[/usr/lib/libSystem.B.dylib], minos: "10.13" },
    {
      format: "macho",
      needed: %w[/usr/lib/libSystem.B.dylib @rpath/OutfittedRubyGMP.framework/OutfittedRubyGMP],
      platform: "ios",
      install_name: "@rpath/OutfittedRuby.framework/OutfittedRuby",
    },
    {
      format: "macho",
      needed: %w[/usr/lib/libSystem.B.dylib],
      platform: "ios",
      install_name: "@rpath/OutfittedRubyGMP.framework/OutfittedRubyGMP",
    },
    { format: "elf", needed: %w[libgmp.so libc.so] },
  ].freeze

  # The processor each format's files are for unless a spec names
  # another as its +cpu+: a default here rather than in DEFAULTS, which
  # would rename every file made before specs had one.
  CPUS = { "elf" => "x86_64", "macho" => "arm64", "pe" => "x86_64" }.freeze

  # The defaults of each format's spec.
  DEFAULTS = {
    "elf" => { versions: [] },
    "macho" => { minos: "14.0", platform: "macos" },
    "pe" => { delayed: [], program: nil },
  }.freeze

  # What the start files that GCC links into each ELF file it makes say of
  # the GCC that compiled them, in the images the Linux rubies build in.
  GCC = "\0GCC: (GNU) 14.2.1\0GCC: (Alpine 15.2.0) 15.2.0\0".b

  # An ELF shared object for +cpu+ (x86_64 unless given: aarch64, i386,
  # arm) that needs +needed+, and from libc.so.6 the symbol versions
  # +versions+, such as "GLIBC_2.34", whose SONAME is +soname+ (none
  # when +nil+), and whose RUNPATH is +runpath+ (none when +nil+),
  # followed by +payload+ and GCC.
  def self.elf(needed: [], payload: "", versions: [], soname: nil, cpu: nil, runpath: nil)
    file({ format: "elf", needed:, versions:, soname:, cpu:, runpath: }.compact, payload.b + GCC)
  end

  # A Mach-O bundle for +cpu+ (arm64 unless given: x86_64) that loads
  # +needed+, built for +platform+ (macos or ios) +minos+ and later,
  # followed by +payload+; with an +install_name+, a dylib that names
  # itself so; with an +rpath+, one that searches there.
  def self.macho(needed: [], payload: "", minos: "14.0", platform: "macos", install_name: nil, rpath: nil, cpu: nil)
    file({ format: "macho", needed:, minos:, platform:, install_name:, rpath:, cpu: }.compact, payload)
  end

  # A PE DLL for +cpu+ (x86_64 unless given: aarch64), or a +program+
  # for the console or windows subsystem, that imports +needed+ and
  # delay-loads +delayed+, followed by +payload+ (where a test can put an
  # embedded manifest).
  def self.pe(needed: [], payload: "", delayed: [], program: nil, cpu: nil)
    file({ format: "pe", needed:, delayed:, program:, cpu: }.compact, payload)
  end

  # The processor +spec+'s file is for.
  def self.cpu(spec)
    spec.fetch(:cpu) { CPUS.fetch(spec.fetch(:format)) }
  end

  # +spec+ with its format's defaults.
  def self.normalize(spec)
    DEFAULTS.fetch(spec.fetch(:format)).merge(spec)
  end

  # The file name of +spec+'s file in DIR.
  def self.name(spec)
    spec = normalize(spec)
    extension = { "elf" => "so", "macho" => spec[:install_name] ? "dylib" : "bundle", "pe" => spec[:program] ? "exe" : "dll" }.fetch(spec.fetch(:format))
    "#{spec.fetch(:format)}-#{Digest::SHA256.hexdigest(spec.sort.to_h.inspect)[0, 12]}.#{extension}"
  end

  # Where +spec+'s file is kept, as base64 text.
  def self.path(spec)
    File.join(DIR, "#{name(spec)}.base64")
  end

  # The bytes of +spec+'s file, then +payload+.
  def self.file(spec, payload)
    path = path(spec)
    raise "no #{name(spec)} for #{normalize(spec)}: add it to Binaries::CATALOG and run test/fixtures/binaries/build.rb" unless File.file?(path)

    File.read(path).unpack1("m") + payload.b
  end
end
