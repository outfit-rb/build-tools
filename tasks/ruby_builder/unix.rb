# frozen_string_literal: true

require "fileutils"
require_relative "recipe"

class RubyBuilder
  # macOS and Linux: a relocatable Ruby, which the build compiles from
  # source (RubyArchive) on its own platform: Ruby's own bin/, its shared
  # libruby and the libraries beside it in lib/, lib/ruby, and
  # libexec/cert.pem.
  class Unix < Recipe
    def build(stage)
      @prefix = unpack_ruby
      copy_ruby(stage)
      finish(stage)
      check_embedder(stage)
      check_ca_order(stage)
      check_gmp(stage)
      check_extension(stage)
    end

    # Fails unless a gem's C extension compiles against the ruby at
    # +stage+, and loads, in a folder whose path has a space
    # (SpacedExtension).
    def check_extension(stage)
      SpacedExtension.new(builder: @builder, folder: File.join(@build_dir, "spaced-extension")).check(stage)
    end

    # Fails unless the ruby at +stage+ uses GMP where the license map has
    # it hold GMP, and only there (Gmp.check).
    def check_gmp(stage)
      Gmp.check(@builder, File.join(stage, "bin", "ruby"), held: Gmp.held?(@builder.platform.name, opt_in: @builder.opt_in?))
    end

    # Fails unless a program that embeds the ruby at +stage+, compiled
    # with the build's C compiler against the ruby's headers and its
    # shared libruby, which it finds in the ruby's lib as an app's run
    # path finds it, names the CA file the ruby's OpenSSL trusts
    # (Embedder).
    def check_embedder(stage)
      embedder = Embedder.new(File.join(@build_dir, "embedder"))
      lib = File.join(stage, "lib")
      @builder.run(@builder.cc, *Embedder.include_options(stage), embedder.write, "-L#{lib}", "-lruby", "-Wl,-rpath,#{lib}", "-o", embedder.program)
      embedder.run(@builder)
    end

    # Fails unless the ruby at +stage+ takes its CA certificates in the
    # order every ruby does (CaOrder), the computer's files first.
    def check_ca_order(stage)
      CaOrder.new(File.join(@build_dir, "ca-order")).run(@builder, File.join(stage, "bin", "ruby"), bundle: File.join(stage, "libexec", "cert.pem"),
        computer: true)
    end

    # Ruby's bin/ruby, with the libruby it loads, which Hardening reads
    # as one program: bin/ruby is Ruby's main.c alone, and the rest of what
    # it runs, its canary and checked calls among it, is libruby's.
    def programs(stage)
      libruby = Dir.glob(File.join(stage, "lib", "libruby.{so.*,*dylib}")).reject { |path| File.symlink?(path) }
      [[File.join(stage, "bin", "ruby"), *libruby]]
    end

    # The prefix of the Ruby the ruby is made from: Ruby built from
    # inputs/sources.yml's ruby-build pin, with musl-ruby's libraries, as
    # RubyArchive builds it, in the job that builds the ruby, so that a move of any of those pins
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

    # The Ruby for this platform, built in the ruby's build
    # folder with the ruby's builder.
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

    # The bundled gems the ruby keeps: those of the source the Ruby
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
