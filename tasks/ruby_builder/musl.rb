# frozen_string_literal: true

require "fileutils"
require_relative "unix"

class RubyBuilder
  # musl Linux (Alpine and the CI images built on it): CRuby built from
  # its pinned source on the computer it is for, as python-build-standalone
  # builds Python, because rv-ruby's musl
  # builds link the standard library's extensions into their own
  # bin/ruby, where a launcher linked against their libruby cannot reach
  # them. It is configured as rv-ruby's
  # glibc builds are, a shared libruby that finds its library from the
  # program that loads it, with YJIT, with each extension a shared
  # object, as on glibc, and OpenSSL, libyaml, libffi, and zlib built
  # from their pinned sources and linked statically into the extensions
  # that use them. musl itself is the computer's: every musl Linux has
  # it, as every glibc Linux has glibc, and its own crypt(3) serves
  # String#crypt, so no libxcrypt ships.
  class Musl < Unix
    # The only libraries bin/ruby and libruby may need: musl's C library,
    # which is also its dynamic linker, and the ruby's own libruby and,
    # in an opt-in ruby, GMP.
    ALLOWED = /\A(?:libc\.musl-(?:x86_64|aarch64)\.so\.1|ld-musl-(?:x86_64|aarch64)\.so\.1|libruby\.so\.[\d.]+|libgmp\.so\.\d+)\z/

    # The architecture of each musl target, as OpenSSL's Configure names
    # its Linux targets.
    ARCHES = { "x86_64-linux-musl" => "x86_64", "aarch64-linux-musl" => "aarch64" }.freeze

    # Strips the extensions, gives each the RUNPATH that finds libruby,
    # gives libruby the RUNPATH that finds GMP beside it where the Ruby
    # links GMP, and checks what bin/ruby needs. musl's dynamic linker
    # finds the libraries a library needs along that library's own
    # RUNPATH, and a program that loads libruby by its path has none that
    # leads to the ruby's lib.
    def finish(stage)
      Pruning.strip_extensions(@builder, File.join(stage, "lib", "ruby"))
      find_libruby(stage)
      Dir.glob(File.join(stage, "lib", "libruby.so.*")).reject { |path| File.symlink?(path) }.each { |path| @builder.run("patchelf", "--set-rpath", "$ORIGIN", path) } if gmp?
      check_dynamic_section(File.join(stage, "bin", "ruby"))
    end

    # The opt-in ruby holds GMP where the license map lists it for that
    # ruby (Gmp.held?), and is otherwise the default ruby's files.
    def opt_in_holds_more?
      Gmp.held?(@builder.platform.name, opt_in: true)
    end

    # Gives each extension in +stage+ the RUNPATH of the ruby's lib from
    # the extension's own folder, in place of the one Ruby's build leaves,
    # which names the build's deps folder and a lib beside the extension.
    # musl's dynamic linker looks for the libruby an extension needs by
    # its name along that RUNPATH, and not among the libraries a program
    # loaded by their paths, so a program that loads libruby by its path
    # can load the extensions only so.
    private def find_libruby(stage)
      lib = Pathname(File.join(stage, "lib"))
      Dir.glob(File.join(stage, "lib", "ruby", "**", "*.so")).each do |extension|
        @builder.run("patchelf", "--set-rpath", "$ORIGIN/#{lib.relative_path_from(File.dirname(extension))}", extension)
      end
    end

    # Builds Ruby, and the libraries its extensions link statically, from
    # their pins (#ruby_build), and returns the prefix, which the
    # Unix recipe copies a ruby from.
    private def unpack_ruby
      gmp.build if gmp?
      prefix = ruby_build.call
      gmp.install(prefix) if gmp?
      prefix
    end

    # Whether this ruby's Ruby links GMP: an opt-in ruby's, where the map
    # lists it (Gmp.held?).
    private def gmp?
      @builder.opt_in? && opt_in_holds_more?
    end

    # How GMP is built for the Ruby, into a prefix in the build folder.
    private def gmp
      Gmp.new(builder: @builder, build_dir: @build_dir)
    end

    # How Ruby, and the libraries its extensions link statically, are
    # built from their pins (RubyBuild).
    def ruby_build
      RubyBuild.new(builder: @builder, build_dir: @build_dir, pins: @builder.sources.fetch("musl-ruby").merge("ruby" => @builder.sources.fetch("ruby")),
        series: @builder.platform.name, openssl_target: "linux-#{ARCHES.fetch(@builder.platform.name)}",
        ldflags: ["-static-libgcc", *Hardening::RUBY_LINK.fetch(:musl)].join(" "), make_options: RubyBuild::Relocatable::PIE,
        library_paths: [*(gmp.prefix if gmp?)], gmp: gmp?)
    end

    # The bundled gems of the source RubyBuild built Ruby from, which
    # may be a later Ruby than the one inputs/sources.yml lists them for
    # (Pruning.bundled_gems).
    private def bundled_gems
      Pruning.bundled_gems(File.join(@build_dir, "sources", "ruby"))
    end

    # The prefix RubyBuild built OpenSSL and libyaml into, whose headers,
    # static libraries, and pkg-config files gems compile against, as
    # the macOS and glibc Linux rubies hold them (Unix::GEM_LIBRARIES).
    private def gem_libraries
      File.join(@build_dir, "deps")
    end

    def hardening_kind
      :musl
    end

    private def check_dynamic_section(output)
      dynamic = @builder.capture("readelf", "-d", output)
      needed = dynamic.scan(/\(NEEDED\)\s+Shared library: \[([^\]]+)\]/).flatten
      foreign = needed.grep_v(ALLOWED)
      raise "#{output} needs libraries a musl Linux does not have: #{foreign.join(', ')}" unless foreign.empty?
    end
  end
end
