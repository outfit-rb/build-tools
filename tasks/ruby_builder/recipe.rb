# frozen_string_literal: true

require "fileutils"

class RubyBuilder
  # What every recipe shares: the builder and the folder it works in.
  class Recipe
    # What a gem compiled against the ruby finds of OpenSSL and libyaml, the
    # libraries the ruby linked into its openssl and psych extensions,
    # which no computer a ruby goes to can be counted on to have: their
    # headers, static libraries, and pkg-config files.
    GEM_LIBRARIES = %w[
      include/openssl
      include/yaml.h
      lib/libssl.a
      lib/libcrypto.a
      lib/libyaml.a
      lib/pkgconfig/openssl.pc
      lib/pkgconfig/libssl.pc
      lib/pkgconfig/libcrypto.pc
      lib/pkgconfig/yaml-0.1.pc
    ].freeze

    # Copies GEM_LIBRARIES from the prefix +from+ into +stage+, each that
    # +from+ holds, with each pkg-config file naming the folder it is in
    # (<tt>${pcfiledir}/../..</tt>) wherever it named +named+, so that it
    # holds wherever the ruby is unpacked. +named+ is the spelling of
    # +from+ that the libraries' build wrote into those files, which is
    # +from+ itself unless the build's programs spell paths another way
    # (MSYS2's /c/work for C:/work).
    def self.copy_gem_libraries(from, stage, named: from)
      GEM_LIBRARIES.each do |path|
        source = File.join(from, path)
        next unless File.exist?(source)

        target = File.join(stage, path)
        FileUtils.mkdir_p(File.dirname(target))
        FileUtils.cp_r(source, target)
        FileUtils.chmod_R("u+w", target)
        File.binwrite(target, File.binread(target).gsub(named, "${pcfiledir}/../..")) if path.end_with?(".pc")
      end
    end

    def initialize(builder:, build_dir:)
      @builder = builder
      @build_dir = build_dir
    end

    # The platforms whose computers can build this recipe's ruby.
    def hosts
      [@builder.platform.name]
    end

    # Whether the platform's opt-in ruby holds more than its default
    # ruby, so that this recipe builds it apart: GMP, where the license map
    # lists it for that ruby (Gmp.held?), or what a recipe adds. Where it
    # doesn't, the opt-in ruby is the default ruby's files (DefaultCopy).
    def opt_in_holds_more?
      Gmp.held?(@builder.platform.name, opt_in: true)
    end

    # Whether this ruby's Ruby links GMP: an opt-in ruby's, where the map
    # lists it.
    private def gmp?
      @builder.opt_in? && Gmp.held?(@builder.platform.name, opt_in: true)
    end

    # The kind of program this recipe's ruby ships, for
    # RubyBuilder::Hardening (:glibc, :musl, :darwin, or :windows), or
    # nil where it ships none.
    def hardening_kind
      nil
    end

    # The programs of the ruby in +stage+: those Hardening reads.
    def programs(_stage)
      []
    end

    # The rest of the object code of each program of the ruby in +stage+
    # that LGPL code may be linked into, and how the build linked it, as a
    # LicenseAudit::SourceBundle::Relink by the program's path in the ruby:
    # none, where the recipe links nothing such into a program.
    def relink(_stage)
      {}
    end

    # Raises, naming what each program lacks, when one lacks a protection
    # Hardening asks for (+stage+ is the ruby's folder).
    def verify_hardening(stage)
      kind = hardening_kind or return
      Hardening.new(kind:, readers:).check(programs(stage))
    end

    # The tools the license audit reads the ruby's compiled files with
    # (LicenseAudit.readers): the building computer's own, or LLVM's in
    # OUTFIT_LLVM.
    def readers
      LicenseAudit.readers
    end
  end
end
