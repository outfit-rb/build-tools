# frozen_string_literal: true

require "fileutils"
require_relative "../../lib/outfit/binary"

class RubyBuilder
  # The Ruby of a Windows ruby: Ruby's DLL and its extensions, built
  # from Ruby's source pin and musl-ruby's library pins, as
  # RubyArchive builds the Ruby of the macOS and glibc Linux rubies, in
  # an MSYS2 of the build's own (Msys2). Ruby's own extensions link
  # OpenSSL, libyaml, libffi, and zlib statically, and GCC's helpers
  # statically too, so that every file of the tree imports only Windows'
  # own DLLs and Ruby's (#check_imports).
  class WindowsRuby
    # OpenSSL's Configure target for each Windows platform. OpenSSL 3.5
    # has none for ARM64, so that one is inputs/openssl/mingwarm64.conf's,
    # which Configure reads, and which leaves out assembly.
    OPENSSL_TARGETS = { "x64-mingw-ucrt" => "mingw64", "aarch64-mingw-ucrt" => "mingwarm64" }.freeze
    OPENSSL_ARM64_CONFIG = File.expand_path("../../inputs/openssl/mingwarm64.conf", __dir__)

    # The DLLs a gem compiled from source against MSYS2's libraries
    # imports, as rugged's extension imports zlib's and ffi's imports
    # libffi's, which this Ruby holds none of, since its own extensions
    # link both statically. The ruby takes them from the pinned MSYS2
    # that built it, the same environment's builds a developer's gem
    # compiled against, into ruby\bin, beside ruby.exe, the folder where
    # Windows looks first for the DLLs of an extension ruby.exe loads.
    # Ruby adds no folder to that search (dln.c loads an extension with
    # LoadLibraryW, and win32/ruby.manifest names no assembly), so no
    # extension finds a DLL in a folder below bin, such as RubyInstaller's
    # ruby_builtin_dlls, which RubyInstaller adds in its start-up code.
    GEM_DLLS = %w[libz-1.dll libffi-8.dll].freeze

    # LLVM's C++ runtime, which no Windows computer has, and which a gem's
    # C++ extension that the CLANGARM64 MSYS2's clang++ compiled imports:
    # libc++.dll, which holds libc++abi and libunwind too, and libunwind.dll,
    # for an extension that imports libunwind's functions from it. The ARM64
    # ruby takes them from the MSYS2 that built it into ruby\bin, as it
    # takes GEM_DLLS. The x64 ruby holds none of GCC's C++ runtime: an
    # extension has it linked in, or its program supplies the DLLs.
    CXX_RUNTIME = { "aarch64-mingw-ucrt" => %w[libc++.dll libunwind.dll] }.freeze

    # Ruby's configure takes cc for CC on MinGW, then, for a bare cc,
    # looks for CXX among cl.exe, CC, and c++ (configure.ac), and the x64
    # MSYS2's cc.exe answers to CC on Windows' file system, which ignores
    # case: GCC's C driver, which links no libstdc++, so rbconfig.rb's CXX
    # would fail every C++ extension's link. Clang, ARM64's compiler, comes
    # before cc in configure's list, and configure then takes clang++.
    CXX_OPTIONS = { "x64-mingw-ucrt" => ["CXX=g++"] }.freeze

    # +readers+ are the Outfit::Binary::Readers that read a PE file's
    # imports.
    def initialize(builder:, build_dir:, readers:)
      @builder = builder
      @build_dir = build_dir
      @readers = readers
      @msys2 = Msys2.new(builder:, build_dir:)
    end

    # What every Ruby's DLL and extensions link with. -static-libgcc has
    # GCC link its helpers into them, and has ARM64's clang link LLVM's
    # libunwind, which YJIT's Rust calls, into Ruby's DLL: a program that
    # embeds the ruby would otherwise have to ship libunwind.dll with it.
    LINK_FLAGS = ["-static-libgcc", *Hardening::RUBY_LINK.fetch(:windows)].freeze

    # Builds the Ruby and returns the prefix it installed into. An opt-in
    # ruby's Ruby links GMP where the license map lists it (Gmp.held?),
    # whose DLL goes in bin/ beside Ruby's.
    def tree
      @msys2.install
      sources = @builder.sources
      pins = sources.fetch("musl-ruby").merge("ruby" => sources.fetch("ruby"))
      install_rust if yjit?
      gmp.build if gmp?
      # --target gives rbconfig.rb a host_alias, which a gem that builds a
      # library for the Ruby's host reads before host (nokogiri's
      # extconf.rb); host alone is x64-w64-mingw32, which no config.sub
      # accepts. CXX, which mkmf compiles and links a gem's C++ with, is
      # GCC's C++ driver on x64 (CXX_OPTIONS).
      prefix = RubyBuild.new(builder: @builder, build_dir: ruby_build_dir, pins:, series: platform, openssl_target: OPENSSL_TARGETS.fetch(platform),
        openssl_options:,
        library: RubyBuild::Shared, runner: @msys2, bundle: BUNDLE, options: ["--target=#{@msys2.chost}", *CXX_OPTIONS.fetch(platform, []), *("--enable-yjit" if yjit?)],
        env: build_environment, ldflags: LINK_FLAGS.join(" "),
        library_paths: [*(gmp.prefix if gmp?)], gmp: gmp?).call
      gmp.install(prefix) if gmp?
      forget_libraries(prefix)
      strip_debug(prefix)
      check_imports(prefix)
      prefix
    end

    # What Ruby's configure and make find on PATH before MSYS2's folders:
    # GMP's DLL, where the Ruby links GMP. miniruby.exe, which make runs,
    # loads that DLL. UCRT64's GCC brings a GMP of MSYS2's own, and
    # CLANGARM64's clang brings none.
    private def build_environment
      gmp? ? { "PATH" => File.join(gmp.prefix, "bin") } : {}
    end

    # Whether the Ruby has YJIT: where the pins give a Rust for its
    # platform (Yjit.rust).
    def yjit?
      !Yjit.rust(@builder.sources, platform).nil?
    end

    # Whether the Ruby links GMP: an opt-in ruby's, where the license map
    # lists it (Gmp.held?).
    def gmp?
      @builder.opt_in? && Gmp.held?(platform, opt_in: true)
    end

    # How GMP is built for the Ruby, in the MSYS2, into a prefix in the
    # build folder.
    def gmp
      Gmp.new(builder: @builder, build_dir: ruby_build_dir, runner: @msys2)
    end

    # What Configure takes beyond the common options: ARM64's target
    # definition, without assembly.
    private def openssl_options
      (platform == "aarch64-mingw-ucrt") ? ["no-asm", "--config=#{@msys2.path(OPENSSL_ARM64_CONFIG)}"] : []
    end

    # The prefix the libraries Ruby's extensions link statically were
    # built into, with their headers, static libraries, and pkg-config
    # files, which a ruby keeps for gems to compile against
    # (Recipe::GEM_LIBRARIES).
    def deps
      File.join(ruby_build_dir, "deps")
    end

    # Removes from the rbconfig.rb of the Ruby at +prefix+ the
    # <tt>--with-*-dir</tt> options whose folder is #deps, as RubyArchive#relocate
    # does for the macOS and Linux Rubies. mkmf reads configure_args back
    # for every extension's <tt>dir_config</tt>, so a gem built from the
    # shipped Ruby would otherwise look in a folder only the computer that
    # built the ruby has. Raises when one of those options remains.
    private def forget_libraries(prefix)
      folder = Regexp.escape(deps)
      Dir.glob(File.join(prefix, "lib", "ruby", "*", "*", "rbconfig.rb")).each do |path|
        text = File.binread(path).gsub(/ ?'--with-[\w-]+-dir=#{folder}'/, "")
        remaining = text[/ ?'--with-[\w-]+-dir=[^']*'/]
        raise "#{path} still holds #{remaining}, a folder of the build" if remaining

        File.binwrite(path, text)
      end
    end

    # Strips the debug information Ruby's build compiles in from
    # Ruby's DLL and every extension, with the MSYS2's strip, as
    # Pruning.strip_extensions strips a Linux Ruby's: nothing an app runs
    # reads it, and it is most of each file's size.
    private def strip_debug(prefix)
      # Relative to the prefix, so that some 200 files stay within the
      # length of a Windows command line.
      files = Dir.glob("{bin/*.dll,lib/ruby/**/*.so}", base: prefix)
      @msys2.run("strip", "--strip-debug", *files, chdir: prefix)
    end

    # The bundled gems the ruby keeps: those of the source the Ruby
    # came from (gems/bundled_gems), which may be newer than the Ruby
    # inputs/sources.yml lists them for.
    def bundled_gems
      File.foreach(File.join(ruby_build_dir, "sources", "ruby", "gems", "bundled_gems")).filter_map { |line| line[/\A[^#\s]+/] }
    end

    # Copies GEM_DLLS and the platform's CXX_RUNTIME from the MSYS2 into
    # the bin folder of the Ruby tree +ruby+.
    def add_dlls(ruby)
      bin = File.join(ruby, "bin")
      FileUtils.mkdir_p(bin)
      [*GEM_DLLS, *CXX_RUNTIME.fetch(platform, [])].each { |name| FileUtils.cp(File.join(msys2_bin, name), bin) }
    end

    # Fails unless a C++ extension compiled against the ruby at +stage+
    # loads there, as a computer without MSYS2 loads it (CxxExtension),
    # one that imports GEM_DLLS does too (GemDllExtension), one compiled
    # with 64-bit lengths, as published gems are, gets right ones
    # (LenWidthExtension), and one compiles and loads in a folder whose path
    # has a space (SpacedExtension).
    def check_extensions(stage)
      CxxExtension.new(builder: @builder, runner: @msys2, folder: File.join(@build_dir, "cxx-extension")).check(stage)
      GemDllExtension.new(builder: @builder, runner: @msys2, folder: File.join(@build_dir, "gem-dll-extension"), readers: @readers).check(stage)
      LenWidthExtension.new(builder: @builder, runner: @msys2, folder: File.join(@build_dir, "len-width-extension")).check(stage)
      SpacedExtension.new(builder: @builder, runner: @msys2, folder: File.join(@build_dir, "spaced-extension")).check(stage)
    end

    # The C compiler of the MSYS2 environment that builds each Windows
    # platform's Ruby (Msys2::ENVIRONMENTS), which an app's C on that
    # platform is compiled with.
    COMPILERS = { "x64-mingw-ucrt" => "gcc", "aarch64-mingw-ucrt" => "clang" }.freeze

    # Fails unless a program that embeds the ruby at +stage+, compiled
    # in the MSYS2 against the import library of Ruby's DLL, and run as a
    # computer without MSYS2 runs it, with the ruby's bin, which holds
    # the DLL, on PATH, names the CA file the ruby's OpenSSL trusts
    # (Embedder).
    def check_embedder(stage)
      embedder = Embedder.new(File.join(@build_dir, "embedder"), program: "embedder.exe")
      lib = File.join(stage, "lib")
      @msys2.run(COMPILERS.fetch(platform), *Embedder.include_options(stage), embedder.write, "-L#{lib}", "-l#{ruby_library(lib)}",
        "-o", embedder.program, chdir: File.dirname(embedder.program))
      embedder.run(@builder, outside(stage))
    end

    # Fails unless the ruby at +stage+, run as a computer without MSYS2
    # runs it, takes its CA certificates in the order every ruby does
    # (CaOrder): on Windows, which keeps none of the computer's files that
    # the order names, the ruby's own file.
    def check_ca_order(stage)
      CaOrder.new(File.join(@build_dir, "ca-order")).run(@builder, File.join(stage, "bin", "ruby.exe"), bundle: BUNDLE.call(stage), computer: false,
        env: outside(stage))
    end

    # Fails unless the ruby at +stage+, run as a computer without MSYS2
    # runs it, uses GMP where it holds it, and only there (Gmp.check).
    def check_gmp(stage)
      Gmp.check(@builder, File.join(stage, "bin", "ruby.exe"), held: gmp?, env: outside(stage))
    end

    # Fails unless the ruby at +stage+, run as a computer without MSYS2
    # runs it, compiles code with YJIT where it holds it, and only there
    # (Yjit.check).
    def check_yjit(stage)
      Yjit.check(@builder, File.join(stage, "bin", "ruby.exe"), held: yjit?, env: outside(stage))
    end

    # The environment of a computer without MSYS2, with the ruby's bin,
    # which holds Ruby's DLL, first on PATH.
    private def outside(stage)
      outside = MiniatureExtension.environment
      outside.merge("PATH" => [File.join(stage, "bin"), outside.fetch("PATH")].join(File::PATH_SEPARATOR))
    end

    # The name a program links Ruby's DLL by, from its import library in
    # +lib+: x64-ucrt-ruby410 for libx64-ucrt-ruby410.dll.a. OpenSSL's
    # libraries there carry the names of import libraries too
    # (#add_gem_libraries), and none of them names Ruby.
    private def ruby_library(lib)
      found = Dir.glob("lib*-ruby*.dll.a", base: lib)
      raise "#{lib} holds no one import library of Ruby's DLL: #{found.join(', ')}" unless found.size == 1

      found.first.to_s.delete_prefix("lib").delete_suffix(".dll.a")
    end

    private def msys2_bin
      File.join(@msys2.root, @msys2.folder, "bin")
    end

    # Copies Recipe::GEM_LIBRARIES from #deps into the Ruby tree +ruby+,
    # with libcrypto.pc's Libs.private appended to its Libs (pkg-config
    # reports Libs.private only for a static link, which Puma's
    # extconf.rb does not ask for, and a static libcrypto.a needs those
    # libraries on MinGW; Ruby's own extconf.rb adds crypt32 for the same
    # reason), and each static OpenSSL library again under the name of an
    # import library. MSYS2's linker takes -llibcrypto, which Puma's
    # extconf.rb asks for before -lcrypto, as libcrypto.dll.a, and a
    # computer whose MSYS2 has OpenSSL has one in its library folder, so
    # a gem would link that DLL unless the ruby's folder, which the
    # linker searches first, has a file by that name. MSYS2 wrote the
    # folder of the build into the pkg-config files in its own spelling.
    def add_gem_libraries(ruby)
      Recipe.copy_gem_libraries(deps, ruby, named: @msys2.path(deps))
      fold_private_libraries(File.join(ruby, "lib", "pkgconfig", "libcrypto.pc"))
      alias_static_libraries(File.join(ruby, "lib"))
    end

    private def fold_private_libraries(pkgconfig)
      return unless File.file?(pkgconfig)

      text = File.binread(pkgconfig)
      private_libraries = text[/^Libs\.private:(.*)$/, 1].to_s.strip
      File.binwrite(pkgconfig, text.sub(/^(Libs:.*)$/) { "#{Regexp.last_match(1)} #{private_libraries}" })
    end

    private def alias_static_libraries(lib)
      %w[libssl libcrypto].each do |name|
        static = File.join(lib, "#{name}.a")
        FileUtils.cp(static, File.join(lib, "#{name}.dll.a")) if File.file?(static)
      end
    end

    # Installs rustc and the Rust standard library from ruby-build's Rust
    # pins for this platform, as RubyArchive installs them, with the
    # installer each tarball carries, run in the MSYS2, whose later
    # commands find rustc by its name, which rbconfig.rb then holds in
    # place of a folder of the build. Outfit's patches have Ruby's configure
    # take YJIT on MinGW. It builds ZJIT there only when asked
    # (configure.ac, JIT_TARGET_OK), and ZJIT's Rust doesn't compile for
    # Windows.
    private def install_rust
      rust = File.join(@build_dir, "rust")
      Yjit.rust(@builder.sources, platform).each do |name, pin|
        source = File.join(@build_dir, "sources", name)
        FileUtils.rm_rf(source)
        FileUtils.mkdir_p(source)
        tarball = @builder.fetch(pin.fetch("url"), pin.fetch("sha256"))
        @msys2.run("tar", "-xJf", @msys2.path(tarball), "-C", @msys2.path(source), "--strip-components=1", "--no-same-owner", chdir: source)
        @msys2.run("sh", "install.sh", "--prefix=#{@msys2.path(rust)}", "--disable-ldconfig", chdir: source)
      end
      @msys2.add_to_path(File.join(rust, "bin"))
    end

    # Fails unless every compiled file of the Ruby at +prefix+ imports
    # only DLLs Windows ships, Ruby's own DLL, and each other.
    private def check_imports(prefix)
      files = Dir.glob(File.join(prefix, "{bin/*.{exe,dll},lib/ruby/**/*.so}"))
      foreign = WindowsRuby.foreign_imports(Outfit::Binary.read(files, readers: @readers))
      raise "Ruby's files import DLLs Windows does not ship:\n#{foreign.join("\n")}" unless foreign.empty?
    end

    # Each DLL that one of +binaries+ (Outfit::Binary, by path) imports
    # and that is neither one of them, in any case, nor one Windows ships
    # (inputs/licenses.yml's system_libraries), as "PATH: DLL".
    def self.foreign_imports(binaries, system: LicenseAudit.system_libraries("windows"))
      own = binaries.keys.map { |path| File.basename(path).downcase }
      binaries.flat_map do |path, binary|
        binary.needed.reject { |dll| own.include?(dll.downcase) || system.any? { |pattern| pattern.match?(dll) } }.map { |dll| "#{path}: #{dll}" }
      end
    end

    # Where the Ruby at a prefix keeps its CA bundle:
    # lib/ruby/ABI/etc/ssl/cert.pem (to which installed.yml's Windows
    # delivery adds an authority), where the Windows series' openssl.rb
    # points OpenSSL unless SSL_CERT_FILE or SSL_CERT_DIR is set, and never in
    # OpenSSL's compiled-in folder (Shared), which an app run without an
    # installer does not have.
    BUNDLE = lambda do |prefix|
      ruby = File.join(prefix, "lib", "ruby")
      File.join(ruby, RubyBuilder.ruby_abi(ruby), "etc", "ssl", "cert.pem")
    end

    private def ruby_build_dir
      File.join(@build_dir, "ruby-build")
    end

    private def platform
      @builder.platform.name
    end
  end
end
