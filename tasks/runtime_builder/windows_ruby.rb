# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "fileutils"
require_relative "../../lib/fledge/binary"

class RuntimeBuilder
  # The Ruby of a Windows runtime whose Ruby pin names no archive: Ruby's
  # DLL and its extensions, built from ruby-build's Ruby pin and
  # musl-ruby's library pins, as RubyArchive builds the Ruby of the macOS
  # and glibc Linux runtimes, in an MSYS2 of the build's own (Msys2).
  # Ruby's own extensions link OpenSSL, libyaml, libffi, and zlib
  # statically, and GCC's helpers statically too, so that every file of
  # the tree imports only Windows' own DLLs and Ruby's (#check_imports).
  # Windows builds it in place of RubyInstaller's tree.
  class WindowsRuby
    # OpenSSL's Configure target for each Windows platform. OpenSSL 3.5
    # has none for ARM64, so that one is runtime/openssl/mingwarm64.conf's,
    # which Configure reads, and which leaves out assembly.
    OPENSSL_TARGETS = { "x64-mingw-ucrt" => "mingw64", "aarch64-mingw-ucrt" => "mingwarm64" }.freeze
    OPENSSL_ARM64_CONFIG = File.expand_path("../../runtime/openssl/mingwarm64.conf", __dir__)

    # The DLLs a gem compiled from source against MSYS2's libraries
    # imports, as rugged's extension imports zlib's and ffi's imports
    # libffi's, which this Ruby holds none of, since its own extensions
    # link both statically. The runtime takes them from the pinned MSYS2
    # that built it, the same environment's builds a developer's gem
    # compiled against, into ruby\bin\ruby_builtin_dlls, which the
    # launcher and ruby.exe add to the folders Windows looks in for an
    # extension's DLLs (windows.c, add_builtin_dlls).
    GEM_DLLS = %w[libz-1.dll libffi-8.dll].freeze

    # The edits of Ruby's source this Ruby takes (RubySource): a script's
    # name stays UTF-8 where the console's code page cannot hold it, and
    # the $LOAD_PATH entries Ruby makes stay UTF-8 under every code page,
    # so an app unpacked into a folder named outside the console's code
    # page starts and sets up its gems, and so does one under code page
    # 65001; and the OpenSSL in openssl.so calls Winsock's socket
    # functions, not those Ruby's DLL exports by the same names.
    EDITS = %i[ruby_c_script_name ruby_c_load_path openssl_extconf_winsock].freeze

    # +readers+ are the Fledge::Binary::Readers that read a PE file's
    # imports.
    def initialize(builder:, build_dir:, readers:)
      @builder = builder
      @build_dir = build_dir
      @readers = readers
      @msys2 = Msys2.new(builder:, build_dir:)
    end

    # Builds the Ruby and returns the prefix it installed into.
    def tree
      @msys2.install
      sources = @builder.sources
      pins = sources.fetch("musl-ruby").merge("ruby" => sources.fetch("ruby-build").fetch("ruby"))
      rust = install_rust
      # --target gives rbconfig.rb a host_alias, which a gem that builds a
      # library for the Ruby's host reads before host (nokogiri's
      # extconf.rb); host alone is x64-w64-mingw32, which no config.sub
      # accepts.
      prefix = RubyBuild.new(builder: @builder, build_dir: ruby_build_dir, pins:, edits: EDITS, openssl_target: OPENSSL_TARGETS.fetch(platform),
        openssl_options:,
        library: RubyBuild::Shared, runner: @msys2, certificates: Certificates, options: ["--target=#{@msys2.chost}", *("--enable-zjit" if rust)],
        env: rust ? { "PATH" => File.join(rust, "bin") } : {}, ldflags: (platform == "x64-mingw-ucrt") ? "-static-libgcc" : nil).call
      forget_libraries(prefix)
      strip_debug(prefix)
      check_imports(prefix)
      prefix
    end

    # What Configure takes beyond the common options: ARM64's target
    # definition, without assembly.
    private def openssl_options
      (platform == "aarch64-mingw-ucrt") ? ["no-asm", "--config=#{@msys2.path(OPENSSL_ARM64_CONFIG)}"] : []
    end

    # The prefix the libraries Ruby's extensions link statically were
    # built into, with their headers, static libraries, and pkg-config
    # files, which a runtime keeps for gems to compile against
    # (Recipe::GEM_LIBRARIES).
    def deps
      File.join(ruby_build_dir, "deps")
    end

    # Removes from the rbconfig.rb of the Ruby at +prefix+ the
    # <tt>--with-*-dir</tt> options whose folder is #deps, as RubyArchive#relocate
    # does for the macOS and Linux Rubies. mkmf reads configure_args back
    # for every extension's <tt>dir_config</tt>, so a gem built from the
    # shipped Ruby would otherwise look in a folder only the computer that
    # built the runtime has. Raises when one of those options remains.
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

    # The bundled gems the runtime keeps: those of the source the Ruby
    # came from (gems/bundled_gems), which may be newer than the Ruby
    # runtime/sources.yml lists them for.
    def bundled_gems
      File.foreach(File.join(ruby_build_dir, "sources", "ruby", "gems", "bundled_gems")).filter_map { |line| line[/\A[^#\s]+/] }
    end

    # Copies GEM_DLLS from the MSYS2 into the Ruby tree +ruby+.
    def add_dlls(ruby)
      builtin = File.join(ruby, "bin", "ruby_builtin_dlls")
      FileUtils.mkdir_p(builtin)
      bin = File.join(@msys2.root, @msys2.folder, "bin")
      GEM_DLLS.each { |name| FileUtils.cp(File.join(bin, name), builtin) }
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
    # a gem would link that DLL unless the runtime's folder, which the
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
    # installer each tarball carries, run in the MSYS2, and returns the
    # prefix; or nil where nothing is pinned for this platform, and the
    # Ruby then has no JIT: Ruby's configure refuses YJIT on MinGW, and
    # builds ZJIT there only when asked (configure.ac, YJIT_SUPPORT and
    # JIT_TARGET_OK).
    private def install_rust
      pins = @builder.sources.dig("ruby-build", "rust", "platforms", platform) or return nil
      rust = File.join(@build_dir, "rust")
      pins.each do |name, pin|
        source = File.join(@build_dir, "sources", name)
        FileUtils.rm_rf(source)
        FileUtils.mkdir_p(source)
        tarball = @builder.fetch(pin.fetch("url"), pin.fetch("sha256"))
        @msys2.run("tar", "-xJf", @msys2.path(tarball), "-C", @msys2.path(source), "--strip-components=1", "--no-same-owner", chdir: source)
        @msys2.run("sh", "install.sh", "--prefix=#{@msys2.path(rust)}", "--disable-ldconfig", chdir: source)
      end
      rust
    end

    # Fails unless every compiled file of the Ruby at +prefix+ imports
    # only DLLs Windows ships, Ruby's own DLL, and each other.
    private def check_imports(prefix)
      files = Dir.glob(File.join(prefix, "{bin/*.{exe,dll},lib/ruby/**/*.so}"))
      foreign = WindowsRuby.foreign_imports(Fledge::Binary.read(files, readers: @readers))
      raise "Ruby's files import DLLs Windows does not ship:\n#{foreign.join("\n")}" unless foreign.empty?
    end

    # Each DLL that one of +binaries+ (Fledge::Binary, by path) imports
    # and that is neither one of them, in any case, nor one Windows ships
    # (runtime/licenses.yml's system_libraries), as "PATH: DLL".
    def self.foreign_imports(binaries, system: LicenseAudit.system_libraries("windows"))
      own = binaries.keys.map { |path| File.basename(path).downcase }
      binaries.flat_map do |path, binary|
        binary.needed.reject { |dll| own.include?(dll.downcase) || system.any? { |pattern| pattern.match?(dll) } }.map { |dll| "#{path}: #{dll}" }
      end
    end

    # How this Ruby finds its CA certificates: in the bundle it carries
    # where RubyInstaller's carries one, lib/ruby/ABI/etc/ssl/cert.pem
    # (to which installed.yml's Windows delivery adds an authority), unless
    # SSL_CERT_FILE names another, as RubyInstaller's does, and never in
    # OpenSSL's compiled-in folder (Shared), which an app run without an
    # installer does not have. OpenSSL reads the file from a variable of
    # its own, renamed as Certificates renames it, which openssl.rb sets
    # before it loads openssl.so.
    module Certificates
      def self.bundle(prefix)
        ruby = File.join(prefix, "lib", "ruby")
        File.join(ruby, RuntimeBuilder.ruby_abi(ruby), "etc", "ssl", "cert.pem")
      end

      def self.edit_openssl(source) = RuntimeBuilder::Certificates.rename_variable(source)

      def self.edit_ruby(ruby)
        openssl_rb = File.join(ruby, RuntimeBuilder.ruby_abi(ruby), "openssl.rb")
        text = File.read(openssl_rb)
        raise "#{openssl_rb} no longer requires 'openssl.so'" unless text.include?("require 'openssl.so'")

        File.write(openssl_rb, text.sub("require 'openssl.so'", <<~RUBY.chomp))
          ENV["#{RuntimeBuilder::Certificates::VARIABLE}"] = ENV["SSL_CERT_FILE"] || File.join(RbConfig::CONFIG["rubylibdir"], "etc", "ssl", "cert.pem")
          require 'openssl.so'
        RUBY
      end
    end

    private def ruby_build_dir
      File.join(@build_dir, "ruby-build")
    end

    private def platform
      @builder.platform.name
    end
  end
end
