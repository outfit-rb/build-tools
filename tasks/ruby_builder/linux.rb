# frozen_string_literal: true

require "etc"
require "fileutils"
require_relative "../../lib/outfit/binary"
require_relative "unix"

class RubyBuilder
  # glibc Linux: the Ruby RubyArchive builds, with its shared libruby,
  # and libxcrypt, which libruby links, beside it in lib/.
  class Linux < Unix
    # libxcrypt's configure options: those of rv-ruby's
    # rv-portable-libxcrypt formula, shared instead of static, and with
    # libxcrypt's own --disable-werror, which drops only the -Werror its
    # configure adds and keeps every warning it enables. libxcrypt 4.5.2
    # does not build otherwise where GCC defaults to C23 (GCC 15) and
    # glibc's strchr keeps its argument's const (glibc 2.43): its
    # crypt-sm3-yescrypt.c and crypt-gost-yescrypt.c assign that result
    # to a char *, which libxcrypt fixed after 4.5.2, in commit
    # 174c24d6e8. The LGPL source bundle
    # (tasks/license_audit/source_bundle.rb) prints these options as the
    # way the ruby's copy was built.
    LIBXCRYPT_CONFIGURE = %w[
      --enable-shared
      --disable-static
      --disable-obsolete-api
      --disable-xcrypt-compat-files
      --disable-failure-tokens
      --disable-valgrind
      --disable-werror
    ].freeze

    # The shared libraries a ruby's programs and libruby may need: glibc's,
    # and the ruby's own libruby and libxcrypt.
    ALLOWED = /\A(?:libc\.so\.6|libm\.so\.6|libdl\.so\.2|libpthread\.so\.0|librt\.so\.1|ld-linux[-\w.]*\.so\.\d|libcrypt\.so\.\d+|libruby\.so\.[\d.]+)\z/

    # Strips debug sections from extensions, and removes the RUNPATH
    # that Ruby's build leaves in openssl.so, zlib.so, and fiddle.so: the
    # build's deps folder, which --with-openssl-dir, --with-zlib-dir, and
    # --with-libffi-dir name. No extension then looks for libraries
    # outside the ruby.
    def finish(stage)
      Pruning.strip_extensions(@builder, File.join(stage, "lib", "ruby"))
      Dir.glob(File.join(stage, "lib", "ruby", "**", "*.so")).each do |extension|
        @builder.run("patchelf", "--remove-rpath", extension) unless @builder.capture("patchelf", "--print-rpath", extension).strip.empty?
      end
      floor = @builder.platform.glibc_minimum.to_s
      late = Linux.above_glibc_floor(stage, floor, readers: Outfit::Binary::Readers.local("linux"))
      raise "these need a glibc newer than #{floor}, the floor of #{@builder.platform} apps: #{late.join(', ')}" unless late.empty?
    end

    # Each ELF file in +stage+ that needs a newer glibc than +floor+, as
    # "PATH (VERSION)", PATH relative to +stage+: the newest GLIBC_
    # symbol version it references, as Outfit::NativeBuild::Floors reads
    # a compiled gem's.
    def self.above_glibc_floor(stage, floor, readers:)
      files = Dir.glob("**/*", base: stage).sort.map { |path| File.join(stage, path) }
      Outfit::Binary.read(files, readers:).filter_map do |path, binary|
        found = binary.glibc_minimum
        "#{path.delete_prefix("#{stage}/")} (#{found})" if found && Gem::Version.new(found) > Gem::Version.new(floor)
      end
    end

    # Builds libxcrypt from its pin, shared, with LIBXCRYPT_CONFIGURE,
    # into a prefix in +build_dir+, and returns the prefix. RubyArchive
    # builds the same library for the Ruby it publishes.
    def self.build_libxcrypt(builder, build_dir)
      pin = builder.sources.fetch("libxcrypt")
      tarball = builder.fetch(pin.fetch("url"), pin.fetch("sha256"))
      source = File.join(build_dir, "libxcrypt")
      prefix = File.join(build_dir, "libxcrypt-prefix")
      FileUtils.mkdir_p(source)
      # The build owns what it unpacks, whoever owned it in the archive:
      # as root in a container, tar otherwise keeps the archive's owners,
      # which a user namespace cannot map.
      builder.run("tar", "-xJf", tarball, "-C", source, "--strip-components=1", "--no-same-owner")
      builder.run("./configure", "--prefix=#{prefix}", *LIBXCRYPT_CONFIGURE, chdir: source)
      builder.run("make", "-j#{Etc.nprocessors}", chdir: source)
      builder.run("make", "install", chdir: source)
      prefix
    end

    # The opt-in ruby holds libxcrypt, which the default ruby doesn't
    # (RubyArchive).
    def opt_in_holds_more?
      true
    end

    def hardening_kind
      :glibc
    end
  end
end
