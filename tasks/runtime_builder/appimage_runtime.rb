# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "etc"
require "fileutils"

class RuntimeBuilder
  # AppImage's type 2 runtime, the program at the front of every
  # AppImage, built from runtime/sources.yml's pins as AppImage's own
  # scripts build it (scripts/common/install-dependencies.sh, then
  # scripts/build-runtime.sh): libfuse and squashfuse built statically,
  # then linked with zlib, Alpine's zstd and mimalloc, and musl into one
  # static program. libfuse is built as its authors release it, since
  # AppImage's patch to its lib/mount.c, which has it run whichever
  # fusermount the runtime finds, FUSE 2's or FUSE 3's, applies to no
  # libfuse from 3.17 on; so the runtime mounts only with FUSE 3's
  # fusermount3. Fledge builds it, where it
  # took AppImage's release, so that a fix to any of those libraries
  # reaches the runtime when its pin moves. zlib is the pin Ruby's zlib
  # extension is built from (musl-ruby), so one move fixes both.
  class AppImageRuntime
    # The C flags AppImage's install-dependencies.sh builds squashfuse
    # with, for a smaller program. zlib keeps its own: from a build split
    # into sections, the linker leaves out zlib's version string, which
    # the license audit finds zlib by.
    SMALL = %w[-ffunction-sections -fdata-sections -Os].freeze

    # libfuse's meson options beyond a static library: only the library,
    # since the runtime links nothing else of it, and /usr/bin as its
    # bindir. libfuse runs fusermount3 from its bindir before it looks
    # on PATH, and its bindir would otherwise be under this build's
    # prefix, a folder the computer that runs the AppImage need not have
    # and may let any of its users make.
    LIBFUSE_OPTIONS = %w[--default-library=static --bindir=/usr/bin -Dutils=false -Dexamples=false -Dtests=false].freeze

    # squashfuse's configure options beyond its prefix and zlib's: the
    # decompressors the runtime's link names are zlib's and zstd's alone.
    SQUASHFUSE_OPTIONS = %w[--disable-shared --enable-static --without-xz --without-lzo --without-lz4].freeze

    # What build-runtime.sh writes at offset 8 of the program once it is
    # stripped: the bytes that make an ELF file an AppImage of type 2.
    MAGIC = "AI\x02".b
    MAGIC_OFFSET = 8

    # +builder+ fetches the pins and runs each step, in +build_dir+;
    # +alpine+ says whether this computer is Alpine Linux.
    def initialize(builder:, build_dir:, alpine: File.exist?("/etc/alpine-release"))
      @builder = builder
      @build_dir = build_dir
      @alpine = alpine
    end

    # Builds the runtime for this computer's architecture into +output+,
    # and returns it.
    def call(output)
      raise "AppImage's runtime links musl statically, so it builds in Alpine Linux; this computer is not Alpine" unless @alpine

      FileUtils.rm_rf(prefix)
      runtime = unpack(sources.fetch("appimage-runtime").fetch("source"), "type2-runtime")
      build_zlib
      build_libfuse
      build_squashfuse
      link(File.join(runtime, "src", "runtime"), output)
    end

    private def sources = @builder.sources

    private def prefix = File.join(@build_dir, "prefix")

    private def build_zlib
      source = unpack(sources.fetch("musl-ruby").fetch("zlib"), "zlib")
      @builder.run("./configure", "--static", "--prefix=#{prefix}", chdir: source)
      make_install(source)
    end

    private def build_libfuse
      source = unpack(sources.fetch("libfuse"), "libfuse")
      @builder.run("meson", "setup", "build", "--prefix=#{prefix}", "--libdir=lib", *LIBFUSE_OPTIONS, chdir: source)
      @builder.run("ninja", "-C", "build", "install", chdir: source)
    end

    # runtime.c includes squashfuse's own headers, which its install
    # leaves out, so they are copied as install-dependencies.sh copies
    # them.
    private def build_squashfuse
      source = unpack(sources.fetch("squashfuse"), "squashfuse")
      @builder.run({ "PKG_CONFIG_PATH" => File.join(prefix, "lib", "pkgconfig") }, "./configure", "--prefix=#{prefix}",
        "--with-zlib=#{prefix}", *SQUASHFUSE_OPTIONS, "CFLAGS=#{SMALL.join(' ')}", "LDFLAGS=-static", chdir: source)
      make_install(source)
      headers = File.join(prefix, "include", "squashfuse")
      FileUtils.mkdir_p(headers)
      FileUtils.cp(Dir.glob(File.join(source, "*.h")), headers)
    end

    private def link(folder, output)
      File.write(File.join(folder, "version"), "https://github.com/AppImage/type2-runtime/commit/#{sources.fetch('appimage-runtime').fetch('commit')[0, 7]}")
      @builder.run("make", "runtime", "CC=#{compiler}", chdir: folder)
      program = File.join(folder, "runtime")
      @builder.run("strip", "--strip-debug", "--strip-unneeded", program, chdir: folder)
      File.open(program, "r+b") { |file| file.pwrite(MAGIC, MAGIC_OFFSET) }
      FileUtils.mkdir_p(File.dirname(output))
      FileUtils.cp(program, output)
      FileUtils.chmod(0o755, output)
      output
    end

    # runtime/Makefile names its compiler, its flags, and the folders it
    # finds squashfuse and libfuse in; the compiler given in its place
    # carries the folders this build installed them into.
    private def compiler
      folders = %w[include include/squashfuse include/fuse3].map { |path| "-I#{File.join(prefix, path)}" }
      [ENV.fetch("CC", "cc"), *folders, "-L#{File.join(prefix, 'lib')}"].join(" ")
    end

    private def make_install(source)
      @builder.run("make", "-j#{Etc.nprocessors}", chdir: source)
      @builder.run("make", "install", chdir: source)
    end

    # The build owns what it unpacks, as RubyBuild's unpack says.
    private def unpack(pin, name)
      tarball = @builder.fetch(pin.fetch("url"), pin.fetch("sha256"))
      folder = File.join(@build_dir, "sources", name)
      FileUtils.rm_rf(folder)
      FileUtils.mkdir_p(folder)
      @builder.run("tar", "-xf", tarball, "-C", folder, "--strip-components=1", "--no-same-owner", chdir: folder)
      folder
    end
  end
end
