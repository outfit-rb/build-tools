# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "digest"
require "fileutils"
require_relative "recipe"
require_relative "../../lib/fledge/binary"

class RuntimeBuilder
  # Windows: RubyInstaller's Ruby, checked against its signature, whose
  # tree goes into ruby\ with its shape unchanged and Fledge's RubyGems
  # defaults in place of RubyInstaller's, and the launcher cross-compiled
  # beside it with llvm-mingw. The launcher loads Ruby's DLL when it runs
  # (runtime/launcher/windows.c), so it needs Ruby's headers to build,
  # and nothing to link. Ruby's own ruby.exe and rubyw.exe are Fledge's,
  # compiled with the same llvm-mingw against the tree's DLL in place of
  # RubyInstaller's (#compile_ruby), as bin/ruby is on macOS and Linux.
  class Windows < Recipe
    # The triple llvm-mingw compiles each Windows target's launcher for.
    TARGETS = { "x64-mingw-ucrt" => "x86_64-w64-mingw32", "aarch64-mingw-ucrt" => "aarch64-w64-mingw32" }.freeze

    # The PE Subsystem of a console program, which Windows gives a
    # console, and of a GUI one, which it does not.
    CONSOLE = 3
    GUI = 2

    # The DLLs a launcher may import: Windows' kernel and its universal C
    # runtime, which every supported Windows ships, and for a windowed
    # one, USER32 for its message box.
    IMPORTS = /\A(?:KERNEL32\.dll|api-ms-win-crt-[a-z0-9-]+\.dll)\z/i
    WINDOWED_IMPORTS = /\AUSER32\.dll\z/i

    # A runtime whose Ruby RubyInstaller built cross-compiles on any
    # computer llvm-mingw is pinned for; one whose Ruby is built here
    # builds on Windows of its own architecture, where MSYS2's compilers
    # run.
    def hosts
      return [@builder.platform.name] if @builder.ruby_built_here?

      @builder.sources.fetch("llvm-mingw").fetch("hosts").keys.reject { |name| Fledge::Platform.find(name).windows? }
    end

    def build(stage)
      @toolchain = unpack_toolchain
      tree = ruby_tree
      compile(tree, File.join(stage, "launcher.exe"))
      ruby = File.join(stage, "ruby")
      FileUtils.cp_r(tree, ruby)
      FileUtils.chmod_R("u+w", ruby)
      Pruning.prune_windows(ruby, bundled_gems)
      add_dlls(ruby)
      @built&.add_gem_libraries(ruby)
      compile_ruby(tree, File.join(ruby, "bin"))
      @builder.install_rubygems_defaults(File.join(ruby, "lib", "ruby"))
      copy_nsis(File.join(stage, "tools", "nsis"))
      copy_rcedit(File.join(stage, "tools", "rcedit.exe"))
      copy_readobj(File.join(stage, "tools", "llvm-readobj.exe"))
    end

    def hardening_kind
      :windows
    end

    # The programs Hardening reads: both launchers, and Ruby's console and
    # GUI programs.
    def programs(stage)
      [
        File.join(stage, "launcher.exe"),
        File.join(stage, "launcherw.exe"),
        File.join(stage, "ruby", "bin", "ruby.exe"),
        File.join(stage, "ruby", "bin", "rubyw.exe"),
      ]
    end

    # LLVM's own tools, which read the Windows runtime's every file for
    # the license audit (Fledge::Binary::Readers.llvm): llvm-mingw's.
    def readers
      Fledge::Binary::Readers.llvm(File.join(@toolchain, "bin"))
    end

    # Where each DLL RubyInstaller's Ruby needs and does not ship goes in
    # ruby\ (runtime/sources.yml, windows-dlls): libz-1.dll beside the
    # zlib.so that imports it, in Ruby's architecture folder, and
    # libgcc_s_seh-1.dll among the DLLs RubyInstaller keeps for Ruby's
    # own, which the launcher adds to the folders Windows looks in for an
    # extension's DLLs (windows.c, add_builtin_dlls).
    DLL_FOLDERS = { "libz-1.dll" => :arch, "libgcc_s_seh-1.dll" => :builtin }.freeze

    # Adds to the Ruby tree +ruby+ each DLL its Ruby needs and does not
    # ship, from its pinned MSYS2 package, and names libz-1.dll in
    # zlib.so's assembly manifest, beside the zlib1.dll it names, so that
    # Windows finds it there as it finds zlib1.dll. Raises when the tree
    # ships one already, whose pin should then go.
    private def add_missing_dlls(ruby)
      lib = File.join(ruby, "lib", "ruby")
      folders = {
        arch: File.join(lib, RuntimeBuilder.ruby_abi(lib), @builder.platform.name),
        builtin: File.join(ruby, "bin", "ruby_builtin_dlls"),
      }
      @builder.sources.fetch("windows-dlls").each do |name, dll|
        pin = dll.fetch("platforms")[@builder.platform.name] or next
        target = File.join(folders.fetch(DLL_FOLDERS.fetch(name)), name)
        raise "#{target} is in RubyInstaller's Ruby already: drop its pin from runtime/sources.yml" if File.exist?(target)

        FileUtils.cp(unpack_dll(name, pin), target)
      end
      manifest = File.join(folders.fetch(:arch), "zlib.so-assembly.manifest")
      File.write(manifest, Windows.name_in_manifest(File.read(manifest), after: "zlib1.dll", name: "libz-1.dll"))
    end

    # Copies into the Ruby tree +ruby+'s <tt>bin\ruby_builtin_dlls</tt>
    # each DLL RubyInstaller keeps beside a bundled gem's extension, where
    # only that extension's own assembly manifest reaches it: libffi-8.dll
    # beside fiddle.so. A gem compiled from source against MSYS2's library
    # of the same name imports it by name, as ffi's ffi_c.so imports
    # libffi-8.dll, and under bundle exec finds it in MSYS2's bin folder,
    # which RubyInstaller adds to the DLL search and an app never has; in
    # ruby_builtin_dlls, which the launcher and the runtime's ruby.exe add
    # to that search (windows.c, add_builtin_dlls), it finds the runtime's.
    # The original stays for its manifest. Raises when the folder already
    # holds another file of the same name.
    def self.reach_gem_dlls(ruby)
      builtin = File.join(ruby, "bin", "ruby_builtin_dlls")
      Dir.glob(File.join(ruby, "lib", "ruby", "gems", "*", "extensions", "*", "*", "*", "*.dll")).each do |dll|
        target = File.join(builtin, File.basename(dll))
        raise "#{target} is another file than #{dll}" if File.exist?(target) && !FileUtils.identical?(target, dll)

        FileUtils.cp(dll, target)
      end
    end

    # The assembly manifest +text+ with a file element for the DLL +name+
    # after the one for +after+, as RubyInstaller writes them.
    def self.name_in_manifest(text, after:, name:)
      element = %(<file name="#{after}"/>)
      raise "the manifest names no #{after}: #{text}" unless text.include?(element)

      text.sub(element, %(#{element}<file name="#{name}"/>))
    end

    # The DLL +name+ from the MSYS2 package +pin+ names, unpacked with
    # 7-Zip and checked against its own SHA-256.
    private def unpack_dll(name, pin)
      package = @builder.fetch_pin(pin.fetch("package"))
      unpacked = File.join(@build_dir, "msys2", name)
      FileUtils.rm_rf(unpacked)
      FileUtils.mkdir_p(unpacked)
      @builder.extract_tar_zst(package, unpacked, pin.fetch("path"))

      file = File.join(unpacked, pin.fetch("path"))
      actual = Digest::SHA256.file(file).hexdigest
      raise "#{file} has SHA-256 #{actual}, not #{pin.fetch('dll_sha256')}" unless actual == pin.fetch("dll_sha256")

      file
    end

    # llvm-readobj, which fledge build runs on Windows to read what an
    # app's compiled gems import: the one file of LLVM's own release,
    # which zstd or 7-Zip unpacks from its long-window archive, pinned by
    # its archive's SHA-256 and its own.
    private def copy_readobj(to)
      pin = @builder.sources.fetch("llvm-readobj")
      archive = @builder.fetch(pin.fetch("url"), pin.fetch("sha256"))
      unpacked = File.join(@build_dir, "llvm-readobj")
      FileUtils.rm_rf(unpacked)
      FileUtils.mkdir_p(unpacked)
      @builder.extract_tar_zst(archive, unpacked, pin.fetch("path"))

      file = File.join(unpacked, pin.fetch("path"))
      actual = Digest::SHA256.file(file).hexdigest
      raise "#{file} has SHA-256 #{actual}, not #{pin.fetch('file_sha256')}" unless actual == pin.fetch("file_sha256")

      FileUtils.mkdir_p(File.dirname(to))
      FileUtils.cp(file, to)
      FileUtils.chmod(0o755, to)
    end

    # rcedit, which fledge build runs on Windows to write an app's
    # version information and icon into its program: Electron's
    # release of it, as electron-builder downloads it, pinned by SHA-256.
    private def copy_rcedit(to)
      pin = @builder.sources.fetch("rcedit")
      FileUtils.mkdir_p(File.dirname(to))
      FileUtils.cp(@builder.fetch(pin.fetch("url"), pin.fetch("sha256")), to)
      FileUtils.chmod(0o755, to)
    end

    # What of NSIS's release fledge build compiles an installer with:
    # its license; makensis, the release's own Windows
    # program, and the zlib1.dll it loads; the stub of solid LZMA
    # compression, NSIS's default and Tauri's, the zlib stub makensis
    # loads as it starts, before a script chooses its compressor, and the
    # uninstaller's icon;
    # the System plug-in, which sets the Start menu shortcut's
    # AppUserModelID, and nsDialogs, which Modern UI's pages use; the
    # script headers; and Modern UI 2 with its dialogs, graphics, and
    # language files. NSIS's source, which LZMA's license (CPL-1.0) asks
    # be available, is in each Windows release's source bundle.
    NSIS = [
      "COPYING",
      "Bin/makensis.exe",
      "Bin/zlib1.dll",
      "Stubs/lzma_solid-x86-unicode",
      "Stubs/zlib-x86-unicode",
      "Stubs/uninst",
      "Plugins/x86-unicode/System.dll",
      "Plugins/x86-unicode/nsDialogs.dll",
      "Include",
      "Contrib/Modern UI 2",
      "Contrib/UIs/modern.exe",
      "Contrib/Graphics",
      "Contrib/Language files",
    ].freeze

    private def copy_nsis(into)
      pin = @builder.sources.fetch("nsis").fetch("binary")
      archive = @builder.fetch(pin.fetch("url"), pin.fetch("sha256"))
      unpacked = File.join(@build_dir, "nsis")
      FileUtils.rm_rf(unpacked)
      FileUtils.mkdir_p(unpacked)
      extract_7z(archive, unpacked)
      release = File.join(unpacked, "nsis-#{@builder.sources.fetch('nsis').fetch('version')}")
      NSIS.each do |path|
        target = File.join(into, path)
        FileUtils.mkdir_p(File.dirname(target))
        FileUtils.cp_r(File.join(release, path), target)
      end
      FileUtils.chmod_R("u+w,go-w", into)
    end

    # Compiles the console launcher to +output+, and the windowed one, a
    # GUI program for windowed apps, beside it as launcherw.exe, as
    # RubyInstaller ships rubyw.exe beside ruby.exe. Both build
    # with warnings as errors, under clang's static analyzer, and may
    # import only what IMPORTS allows.
    private def compile(tree, output)
      sources = %w[windows.c scrub.c config.c bundler.c].map { |file| File.join(LAUNCHER, file) }
      flags = ["-std=gnu11", *WARNINGS, "-municode", "-DFLEDGE_RUBY_DLL=L\"#{ruby_dll(tree)}\"", *includes(tree)]
      sources.each do |source|
        report = File.join(@build_dir, "#{File.basename(source, '.c')}.plist")
        @builder.run(tool("clang"), "--analyze", "-Xclang", "-analyzer-werror", *flags, source, "-o", report)
        @builder.run(tool("clang"), "--analyze", "-Xclang", "-analyzer-werror", *flags, "-DFLEDGE_WINDOWED", source, "-o", report)
      end
      resources = File.join(@build_dir, "windows.res.o")
      @builder.run(tool("windres"), "windows.rc", "-O", "coff", "-o", resources, chdir: LAUNCHER)
      windowed = File.join(File.dirname(output), "launcherw.exe")
      @builder.run(tool("clang"), "-O2", *flags, *sources, resources, *Hardening::LINK.fetch(:windows), "-mconsole", "-s", "-o", output)
      @builder.run(tool("clang"), "-O2", *flags, "-DFLEDGE_WINDOWED", *sources, resources, *Hardening::LINK.fetch(:windows), "-mwindows", "-s",
        "-o", windowed)
      check(output, CONSOLE, IMPORTS)
      check(windowed, GUI, Regexp.union(IMPORTS, WINDOWED_IMPORTS))
    end

    # Compiles Ruby's own programs, ruby.exe and its GUI twin rubyw.exe,
    # into +bin+, in place of RubyInstaller's: Ruby's main.c
    # (runtime/launcher/ruby_main.c) with Fledge's hand-off to the app's
    # launcher (windows_relaunch.c), linked against Ruby's DLL
    # through the tree's import library, as RubyInstaller links its own,
    # with the launcher's manifest, so a Ruby the app starts has the
    # app's code page. Each may import Ruby's DLL besides what
    # the launcher may.
    RUBY_SOURCES = %w[ruby_main.c windows_relaunch.c config.c].freeze

    private def compile_ruby(tree, bin)
      sources = RUBY_SOURCES.map { |file| File.join(LAUNCHER, file) }
      flags = ["-std=gnu11", *WARNINGS, "-municode", *includes(tree)]
      sources.each do |source|
        report = File.join(@build_dir, "#{File.basename(source, '.c')}.plist")
        @builder.run(tool("clang"), "--analyze", "-Xclang", "-analyzer-werror", *flags, source, "-o", report)
      end
      resources = File.join(@build_dir, "windows.res.o")
      import = File.join(tree, "lib", "lib#{ruby_dll(tree)}.a")
      raise "#{tree} has no import library for its Ruby DLL: #{import}" unless File.file?(import)

      allowed = Regexp.union(IMPORTS, /\A#{Regexp.escape(ruby_dll(tree))}\z/i)
      { "ruby.exe" => ["-mconsole", CONSOLE], "rubyw.exe" => ["-mwindows", GUI] }.each do |name, (subsystem_flag, subsystem)|
        program = File.join(bin, name)
        FileUtils.rm_f(program)
        @builder.run(tool("clang"), "-O2", *flags, *sources, resources, import, *Hardening::LINK.fetch(:windows), subsystem_flag, "-s", "-o", program)
        check(program, subsystem, allowed)
      end
    end

    private def check(program, subsystem, allowed)
      binary = Fledge::Binary.read([program], readers:)[program] or raise "#{program} is not a Windows program"
      raise "#{program} has PE subsystem #{binary.subsystem}, not #{subsystem}" unless binary.subsystem == subsystem

      imports = binary.needed
      raise "#{program} imports no DLLs, which is not a Windows program" if imports.empty?

      foreign = imports.grep_v(allowed)
      raise "#{program} imports DLLs Windows does not ship: #{foreign.join(', ')}" unless foreign.empty?
    end

    private def tool(name, prefix: "#{TARGETS.fetch(@builder.platform.name)}-")
      File.join(@toolchain, "bin", "#{prefix}#{name}")
    end

    private def includes(tree)
      headers = Dir.glob(File.join(tree, "include", "ruby-*")).first or raise "#{tree} has no Ruby headers"
      ["-isystem", headers, "-isystem", File.join(headers, @builder.platform.name), "-I", LAUNCHER]
    end

    # The name of Ruby's DLL in bin\, such as x64-ucrt-ruby410.dll.
    private def ruby_dll(tree)
      dlls = Dir.glob(File.join(tree, "bin", "*-ruby*.dll"))
      raise "#{tree}/bin holds no single Ruby DLL: #{dlls}" unless dlls.size == 1

      File.basename(dlls.first.to_s)
    end

    # The Ruby tree the runtime is made from: Fledge's own, built here
    # from source when the platform's Ruby pin names no archive
    # (WindowsRuby), or else RubyInstaller's.
    private def ruby_tree
      return unpack_rubyinstaller unless @builder.ruby_built_here?

      @built = WindowsRuby.new(builder: @builder, build_dir: @build_dir, readers:)
      @built.tree
    end

    # The bundled gems the runtime keeps: those of the source a Ruby built
    # here came from, or else those runtime/sources.yml lists.
    private def bundled_gems
      @built ? @built.bundled_gems : @builder.bundled_gems
    end

    # Puts into the Ruby tree +ruby+ the DLLs an app's gems may import
    # that its Ruby does not ship: from the MSYS2 that built a Ruby built
    # here (WindowsRuby::GEM_DLLS), or else from the pins of those
    # RubyInstaller's Ruby lacks (#add_missing_dlls, .reach_gem_dlls).
    private def add_dlls(ruby)
      return @built.add_dlls(ruby) if @built

      add_missing_dlls(ruby)
      Windows.reach_gem_dlls(ruby)
    end

    private def unpack_rubyinstaller
      pin = @builder.sources.fetch("ruby").fetch("platforms").fetch(@builder.platform.name)
      archive = @builder.fetch_pin(pin)
      verify(archive, pin.fetch("signature"))
      unpacked = File.join(@build_dir, "rubyinstaller")
      FileUtils.mkdir_p(unpacked)
      extract_7z(archive, unpacked)
      trees = Dir.glob(File.join(unpacked, "*")).select { |path| File.directory?(path) }
      raise "#{archive} does not hold one RubyInstaller tree: #{trees}" unless trees.size == 1

      trees.first.to_s
    end

    # Checks +archive+ against its detached signature with gpgv, which
    # trusts only the keyring it is given: here, the one key the pin
    # names, and the signature must be that key's, by fingerprint.
    private def verify(archive, pin)
      signature = @builder.fetch_pin(pin)
      key = pin.fetch("key")
      keyring = File.join(@build_dir, "rubyinstaller-signing-key.gpg")
      File.binwrite(keyring, Armor.dearmor(File.read(@builder.fetch(key.fetch("url"), key.fetch("sha256")))))
      gpgv = @builder.which("gpgv") or raise "checking RubyInstaller's signature needs gpgv (GnuPG) on PATH"
      status = @builder.capture(gpgv, "--keyring", keyring, "--status-fd", "1", signature, archive)
      fingerprint = key.fetch("fingerprint")
      raise "#{archive} is not signed by #{fingerprint}" unless status.match?(/^\[GNUPG:\] VALIDSIG #{fingerprint} /)

      puts "#{File.basename(archive)}: good signature from #{fingerprint}"
    end

    # 7-Zip where it is installed (Ubuntu's and Windows' runners, and the
    # 7za mise.toml pins on Windows), and libarchive's bsdtar otherwise
    # (macOS's own tar). Each reads 7-Zip archives and zip files alike.
    private def extract_7z(archive, into)
      if (seven_zip = @builder.which("7zz", "7z", "7za"))
        @builder.run(seven_zip, "x", "-y", "-bd", "-o#{into}", archive, out: File::NULL)
      elsif (bsdtar = @builder.which("bsdtar"))
        @builder.run(bsdtar, "-xf", archive, "-C", into)
      else
        raise "unpacking #{archive} needs 7z or bsdtar on PATH"
      end
    end

    # llvm-mingw for the computer the build runs on: a tarball for a Unix
    # one, and a zip file, with the release's one folder in it, for
    # Windows. Unpacked as llvm-mingw in the build folder, which it
    # answers.
    def unpack_toolchain
      pin = @builder.sources.fetch("llvm-mingw").fetch("hosts").fetch(@builder.host.name)
      archive = @builder.fetch(pin.fetch("url"), pin.fetch("sha256"))
      toolchain = File.join(@build_dir, "llvm-mingw")
      FileUtils.rm_rf(toolchain)
      FileUtils.mkdir_p(toolchain)
      return unpack_zip_folder(archive, toolchain) if archive.end_with?(".zip")

      @builder.run("tar", "-xJf", archive, "-C", toolchain, "--strip-components=1")
      toolchain
    end

    # Unpacks the zip file +archive+, whose one top folder holds what it
    # carries, as +folder+.
    private def unpack_zip_folder(archive, folder)
      unpacked = "#{folder}.unpacked"
      FileUtils.rm_rf(unpacked)
      FileUtils.mkdir_p(unpacked)
      extract_7z(archive, unpacked)
      tops = Dir.children(unpacked)
      raise "#{archive} does not hold one folder: #{tops}" unless tops.size == 1

      FileUtils.rm_rf(folder)
      File.rename(File.join(unpacked, tops.first.to_s), folder)
      FileUtils.rm_rf(unpacked)
      folder
    end
  end
end
