# frozen_string_literal: true

require "digest"
require "fileutils"
require_relative "recipe"
require_relative "../../lib/outfit/binary"

class RubyBuilder
  # Windows: the Ruby WindowsRuby builds on Windows of the ruby's own
  # architecture, where MSYS2's compilers run, at the ruby's top with
  # its shape unchanged, as every desktop ruby is laid out, with Ruby's
  # own ruby.exe and rubyw.exe. llvm-mingw's LLVM
  # tools read its files for the license audit and Hardening.
  class Windows < Recipe
    def build(stage)
      toolchain
      @built = WindowsRuby.new(builder: @builder, build_dir: @build_dir, readers:)
      FileUtils.cp_r(File.join(@built.tree, "."), stage)
      FileUtils.chmod_R("u+w", stage)
      Pruning.prune_windows(stage, @built.bundled_gems)
      @built.add_dlls(stage)
      @built.add_gem_libraries(stage)
      @built.check_extensions(stage)
      @built.check_embedder(stage)
      @built.check_ca_order(stage)
      @built.check_gmp(stage)
    end

    def hardening_kind
      :windows
    end

    # The opt-in ruby holds GMP where the license map lists it for that
    # ruby (Gmp.held?), and is otherwise the default ruby's files.
    def opt_in_holds_more?
      Gmp.held?(@builder.platform.name, opt_in: true)
    end

    # The programs Hardening reads: Ruby's console and GUI programs.
    def programs(stage)
      [
        File.join(stage, "bin", "ruby.exe"),
        File.join(stage, "bin", "rubyw.exe"),
      ]
    end

    # LLVM's own tools, which read the Windows ruby's every file for
    # the license audit (Outfit::Binary::Readers.llvm): llvm-mingw's.
    def readers
      Outfit::Binary::Readers.llvm(File.join(toolchain, "bin"))
    end

    # llvm-mingw, unpacked once for this recipe: an opt-in ruby copied
    # from the default ruby (DefaultCopy) reads its files with it
    # without building.
    private def toolchain
      @toolchain ||= unpack_toolchain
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
