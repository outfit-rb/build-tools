# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "fileutils"
require_relative "recipe"

class RuntimeBuilder
  # macOS and Linux: a relocatable Ruby, which the build compiles from
  # source (RubyArchive) on its own platform: Ruby's own bin/, its shared
  # libruby and the libraries beside it in lib/, lib/ruby, and
  # libexec/cert.pem.
  class Unix < Recipe
    def build(stage)
      @prefix = unpack_ruby
      copy_ruby(stage)
      finish(stage)
    end

    # Ruby's bin/ruby, with the libruby it loads, which Hardening reads
    # as one program: bin/ruby is Ruby's main.c alone, and the rest of what
    # it runs, its canary and checked calls among it, is libruby's.
    def programs(stage)
      libruby = Dir.glob(File.join(stage, "lib", "libruby.{so.*,*dylib}")).reject { |path| File.symlink?(path) }
      [[File.join(stage, "bin", "ruby"), *libruby]]
    end

    # The prefix of the Ruby the runtime is made from: Ruby built from
    # runtime/sources.yml's ruby-build pin, with musl-ruby's libraries, as
    # RubyArchive builds the Ruby Fledge publishes for developers, in the
    # job that builds the runtime, so that a move of any of those pins
    # needs no archive published first; or the Ruby an earlier build
    # compiled from the same inputs (BuiltRuby), unpacked, since each Ruby
    # it compiles is kept for later builds.
    private def unpack_ruby
      @built = ruby_archive
      store = @builder.built_rubies
      key = @builder.ruby_key
      return @built.prefix if store.unpack(key, @built)

      prefix = @built.ruby
      store.keep(key, @built)
      prefix
    end

    # Fledge's own Ruby for this platform, built in the runtime's build
    # folder with the runtime's builder.
    private def ruby_archive
      require_relative "../ruby_archive"
      RubyArchive.new(platform: @builder.platform, work: File.join(@build_dir, "ruby-build"), builder: @builder)
    end

    # Copies the Ruby's bin/ (its ruby and the gems' executables),
    # lib/ruby, Ruby's headers (include/, which require "mkmf" looks for;
    # Pruning.prune), the shared libraries at the top of lib/
    # (#copy_libraries), and the CA bundle.
    private def copy_ruby(stage)
      FileUtils.mkdir_p(File.join(stage, "lib"))
      FileUtils.cp_r(File.join(@prefix, "bin"), File.join(stage, "bin"))
      FileUtils.cp_r(File.join(@prefix, "lib", "ruby"), File.join(stage, "lib", "ruby"))
      # Ruby's own headers, which mkmf reads, and those of the libraries
      # gems compile against (#gem_libraries), and no other.
      FileUtils.mkdir_p(File.join(stage, "include"))
      Dir.glob(File.join(@prefix, "include", "ruby-*")).each { |headers| FileUtils.cp_r(headers, File.join(stage, "include")) }
      Unix.copy_gem_libraries(gem_libraries, stage)
      FileUtils.chmod_R("u+w", [File.join(stage, "lib"), File.join(stage, "bin"), File.join(stage, "include")])
      removed = Pruning.prune(File.join(stage, "lib", "ruby"), bundled_gems)
      Pruning.prune_bin(File.join(stage, "bin"), removed)
      FileUtils.mkdir_p(File.join(stage, "libexec"))
      FileUtils.cp(File.join(@prefix, "libexec", "cert.pem"), File.join(stage, "libexec", "cert.pem"))
      copy_libraries(stage)
    end

    # The prefix that holds GEM_LIBRARIES: the one the libraries of the
    # Ruby were built into.
    private def gem_libraries
      @built.deps
    end

    # The bundled gems the runtime keeps: those of the source the Ruby
    # came from.
    private def bundled_gems
      @built.bundled_gems
    end

    # Copies the shared libraries at the top of the Ruby's lib/, libruby
    # and, on glibc Linux, the libcrypt it links, with the links that name
    # them as they are, so that bin/ruby, the extensions, and a gem's mkmf
    # (-lruby) find each by the name it was linked with.
    private def copy_libraries(stage)
      lib = File.join(@prefix, "lib")
      Dir.children(lib).sort.grep(/\A[^.].*\.(?:so(?:\.[\d.]+)?|dylib)\z/).each do |name|
        FileUtils.cp(File.join(lib, name), File.join(stage, "lib", name), preserve: true) unless File.symlink?(File.join(lib, name))
        File.symlink(File.readlink(File.join(lib, name)), File.join(stage, "lib", name)) if File.symlink?(File.join(lib, name))
      end
    end
  end
end
