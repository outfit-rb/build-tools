# frozen_string_literal: true

require "etc"
require "fileutils"
require_relative "../../lib/outfit/binary"
require_relative "unix"

class RubyBuilder
  # glibc Linux: the Ruby RubyArchive builds, with its shared libruby,
  # and in an opt-in ruby libxcrypt, which libruby links, beside it in
  # lib/.
  class Linux < Unix
    # libxcrypt's configure options: those of rv-ruby's
    # rv-portable-libxcrypt formula, shared instead of static, and with
    # libxcrypt's own --disable-werror, which drops only the -Werror its
    # configure adds and keeps every warning it enables. libxcrypt 4.5.2
    # does not build otherwise where GCC defaults to C23 (GCC 15) and
    # glibc's strchr keeps its argument's const (glibc 2.43): its
    # crypt-sm3-yescrypt.c and crypt-gost-yescrypt.c assign that result
    # to a char *, which libxcrypt fixed after 4.5.2, in commit
    # 174c24d6e8. The source bundle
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
    # and the ruby's own libruby, libxcrypt, and GMP.
    ALLOWED = /\A(?:libc\.so\.6|libm\.so\.6|libdl\.so\.2|libpthread\.so\.0|librt\.so\.1|ld-linux[-\w.]*\.so\.\d|libcrypt\.so\.\d+|libgmp\.so\.\d+|libruby\.so\.[\d.]+)\z/

    # Builds the ruby, and shows what its String#crypt gives
    # (Crypt.check), but for a default ruby whose license map lists no
    # code for the method.
    def build(stage)
      super
      return unless @builder.opt_in? || Crypt.held?(@builder.platform.name, opt_in: false)

      Crypt.check(@builder, File.join(stage, "bin", "ruby"))
    end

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
      Linux.check_glibc(stage, @builder.platform.glibc_minimum(opt_in: @builder.opt_in?).to_s, builder: @builder,
        readers: Outfit::Binary::Readers.local("linux"))
    end

    # Fails unless the ruby at +stage+ was linked against the glibc of its
    # floor, +floor+, whose start code its every program holds, as getconf
    # in +builder+'s computer names it, and no ELF file of it needs a newer
    # glibc (Linux.above_glibc_floor, reading with +readers+). An older
    # glibc would hold the ruby to its floor and still link in another
    # glibc's start code, which on aarch64 before glibc 2.37 has no linking
    # exception (Outfit::Platform::DEFAULT_GLIBC_MINIMUMS).
    def self.check_glibc(stage, floor, builder:, readers:)
      linked = builder.capture("getconf", "GNU_LIBC_VERSION").strip.delete_prefix("glibc ")
      raise "#{builder.platform}'s ruby is built against glibc #{linked}, and its floor is glibc #{floor}" unless linked == floor

      late = Linux.above_glibc_floor(stage, floor, readers:)
      raise "these need a glibc newer than #{floor}, the floor of #{builder.platform} apps: #{late.join(', ')}" unless late.empty?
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

    # The pin of inputs/sources.yml, and the source of the license map's
    # entries that describe libxcrypt.
    LIBXCRYPT = "libxcrypt"

    # Whether the ruby of the platform named +platform+, or with +opt_in+
    # its opt-in ruby, holds libxcrypt: whether the license map +map+ lists
    # an entry built from its pin for that ruby. licensing.md allows
    # libxcrypt's LGPL-2.1-or-later only in an opt-in ruby.
    def self.libxcrypt?(platform, opt_in:, map: YAML.safe_load_file(LicenseAudit::MAP))
      LicenseAudit.entries(map, platform, opt_in:).any? { |entry| entry["source"] == LIBXCRYPT }
    end

    # Builds libxcrypt from its pin, shared, with LIBXCRYPT_CONFIGURE,
    # into a prefix in +build_dir+, and returns the prefix. RubyArchive
    # builds the same library for the Ruby it publishes.
    def self.build_libxcrypt(builder, build_dir)
      pin = builder.sources.fetch(LIBXCRYPT)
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

    # bin/ruby's own object code, Ruby's main.c as Ruby's build compiled
    # it, which with the ruby's libruby is all of bin/ruby but what GCC and
    # glibc link into every program, and how to link it again: with the
    # flags and libraries the ruby's Ruby records (RbConfig), but the
    # folders of the build they name, and the -pie Ruby's build adds as it
    # links (RubyBuild::Relocatable::PIE), so that bin/ruby finds libruby
    # by an RPATH, as RubyArchive#set_rpaths leaves it. The build links bin/ruby again so, beside the ruby's own, and
    # fails unless that program runs, so that the command the ruby's
    # notices give works (LicenseAudit::SourceBundle). Fails first unless
    # the ruby is built against the glibc whose source it carries, if it
    # carries one (Linux.check_glibc_source).
    def relink(stage)
      Linux.check_glibc_source(@builder)
      ldflags, mainlibs = @builder.capture(File.join(stage, "bin", "ruby"), "-e", 'puts RbConfig::CONFIG.values_at("LDFLAGS", "MAINLIBS")').lines.map(&:split)
      relink = LicenseAudit::SourceBundle::Relink.new(objects: [File.join(@built.build_dir, "sources", "ruby", "main.o")],
        flags: ["-pie", *ldflags.grep_v(/\A-L/)], libraries: ["-Llib", "-lruby", *mainlibs.uniq, "-Wl,--disable-new-dtags,-rpath,$ORIGIN/../lib"])
      check_relink(stage, relink)
      { "bin/ruby" => relink }
    end

    # Fails unless +relink+ links, in the ruby at +stage+, a bin/ruby that
    # runs Ruby as the ruby's own does.
    private def check_relink(stage, relink)
      relinked = File.join("bin", "ruby-relinked")
      @builder.run(@builder.cc, *relink.flags, *relink.objects, *relink.libraries, "-o", relinked, chdir: stage)
      ran = @builder.capture(File.join(stage, relinked), "-e", "print RUBY_DESCRIPTION")
      FileUtils.rm_f(File.join(stage, relinked))
      expected = @builder.capture(File.join(stage, "bin", "ruby"), "-e", "print RUBY_DESCRIPTION")
      raise "bin/ruby linked again from #{relink.objects.join(', ')} printed #{ran.inspect}, not #{expected.inspect}" unless ran == expected
    end

    # Fails unless the glibc +builder+'s computer links against, as rpm
    # names its glibc-devel, is the build whose source the ruby carries
    # (inputs/sources.yml, glibc), where the license map has the ruby
    # carry glibc's source (LicenseAudit.entries, +map+): the ruby holds
    # the start code of the glibc it is linked against.
    def self.check_glibc_source(builder, map: YAML.safe_load_file(LicenseAudit::MAP))
      entries = LicenseAudit.entries(map, builder.platform.name, opt_in: builder.opt_in?)
      return unless entries.any? { |entry| entry["source"] == "glibc" }

      linked = builder.capture("rpm", "-q", "--queryformat", "%{VERSION}-%{RELEASE}", "glibc-devel").strip
      carried = builder.sources.fetch("glibc").fetch("version")
      return if linked == carried

      raise "#{builder.platform}#{' opt-in' if builder.opt_in?} ruby is built against glibc #{linked}, and would carry the source of glibc #{carried}"
    end

    # The opt-in ruby is built apart from the default ruby on every glibc
    # platform: aarch64-linux's is linked against another glibc, and
    # x86_64-linux's holds GMP or libxcrypt as the license map lists them.
    def opt_in_holds_more?
      true
    end

    def hardening_kind
      :glibc
    end
  end
end
