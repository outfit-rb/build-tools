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
  # Windows: Fledge's own build of Ruby (WindowsRuby), which builds on
  # Windows of the runtime's own architecture, where MSYS2's compilers
  # run, and whose tree goes into ruby\ with its shape unchanged and
  # Fledge's RubyGems defaults added, and the launcher compiled beside it
  # with llvm-mingw. The
  # launcher loads Ruby's DLL when it runs (runtime/launcher/windows.c),
  # so it needs Ruby's headers to build, and nothing to link. Ruby's own
  # ruby.exe and rubyw.exe are Fledge's, compiled with the same llvm-mingw
  # against the tree's DLL (#compile_ruby), as bin/ruby is on macOS and
  # Linux.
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

    def build(stage)
      @toolchain = unpack_toolchain
      @built = WindowsRuby.new(builder: @builder, build_dir: @build_dir, readers:)
      tree = @built.tree
      compile(tree, File.join(stage, "launcher.exe"))
      ruby = File.join(stage, "ruby")
      FileUtils.cp_r(tree, ruby)
      FileUtils.chmod_R("u+w", ruby)
      Pruning.prune_windows(ruby, @built.bundled_gems)
      @built.add_dlls(ruby)
      @built.add_gem_libraries(ruby)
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
    # Ruby installs rubyw.exe beside ruby.exe. Both build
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
    # into +bin+, in place of the ones the Ruby's build installed: Ruby's
    # main.c (runtime/launcher/ruby_main.c) with Fledge's hand-off to the
    # app's launcher (windows_relaunch.c), linked against Ruby's DLL
    # through the tree's import library, with the launcher's manifest, so
    # a Ruby the app starts has the app's code page. Each may import
    # Ruby's DLL besides what the launcher may.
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

    # 7-Zip where it is installed (Windows' runners, and the 7za mise.toml
    # pins on Windows), and libarchive's bsdtar otherwise. Each reads 7-Zip
    # archives and zip files alike.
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
