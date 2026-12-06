# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "fileutils"

class RuntimeBuilder
  # What every recipe shares: the builder, the folder it works in, and
  # where the launcher's sources are.
  class Recipe
    LAUNCHER = File.join(ROOT, "runtime", "launcher")

    # What a gem fledge build compiles finds of OpenSSL and libyaml, the
    # libraries the runtime's Ruby linked into its openssl and psych
    # extensions, which no computer an app goes to can be counted on to
    # have: their headers, static libraries, and pkg-config files, as
    # jdx/ruby keeps them in its tree for compiling gems
    # (libexec/package.rb, copy_native_gem_dependencies, at 09c4b6b).
    # No app holds them (Fledge::Assembly::RuntimeFolder).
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
    # holds wherever the runtime is unpacked. +named+ is the spelling of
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

    # The platforms whose computers can build this recipe's runtime.
    def hosts
      [@builder.platform.name]
    end

    # The kind of program this recipe compiles, for RuntimeBuilder::Hardening
    # (:glibc, :musl, :darwin, or :windows), or nil where it compiles
    # none.
    def hardening_kind
      nil
    end

    # The programs this recipe compiled in +stage+: those Hardening reads.
    def programs(_stage)
      []
    end

    # The object files, one array for each program, that this recipe
    # linked its programs from, which Hardening reads too (as the kind's
    # objects: :glibc_objects, :musl_objects, or :darwin_objects): none.
    def objects
      []
    end

    # Raises, naming what each compiled program lacks, when one lacks a
    # protection Hardening asks for (+stage+ is the runtime's folder).
    # A program's object files are read too, where the program holds
    # libruby, whose own canary and checked calls would otherwise pass
    # for Fledge's.
    def verify_hardening(stage)
      kind = hardening_kind or return
      Hardening.new(kind:, readers:).check(programs(stage))
      Hardening.new(kind: :"#{kind}_objects", readers:).check(objects) unless objects.empty?
    end

    # The tools the license audit reads the runtime's compiled files with
    # (LicenseAudit.readers): the building computer's own, or LLVM's in
    # FLEDGE_LLVM.
    def readers
      LicenseAudit.readers
    end
  end
end
