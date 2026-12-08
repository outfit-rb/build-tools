# frozen_string_literal: true

require_relative "../gem_folder"

module Fledge
  class NativeBuild
    # What a gem's build left in its folder, which ships beside the gem's
    # own files, and what of it Ruby may load, which the checks read.
    #
    # RubyGems leaves a gem's folder as its build left it: an extconf.rb's
    # Makefile installs the extension into the gem's first require path,
    # and RubyGems then runs <tt>make clean</tt>; a Rakefile's build is
    # left whole, wherever it wrote; only the build's logs are removed
    # (Gem::Ext::ExtConfBuilder.build, Gem::Ext::RakeBuilder.build, and
    # Gem::Ext::Builder#build_extension, at RubyGems 4.1.0.beta2). So
    # under <tt>bundle exec</tt> a gem's Ruby may read, by its path, any
    # file its build left: the library ffi-compiler leaves for ffi_lib in
    # <tt>ext/ARCH-OS</tt>, or data an extconf.rb generates. Every such
    # file ships at its path; the linkage and floors checks read those in
    # the gem's require paths and the shared libraries, which Ruby, ffi,
    # and fiddle open.
    module BuiltFiles # :nodoc:
      # The names of shared libraries, which ffi_lib, Fiddle.dlopen, and
      # require open by path: Ruby's DLEXT on each platform (+so+,
      # +bundle+, +dll+), and ffi's LIBSUFFIX (+so+, +dylib+, +dll+), with
      # the version numbers a library's file name may carry.
      LIBRARY = /\.(?:so(?:\.\d+)*|bundle|dylib|dll)\z/

      # The debug symbols Apple's linker writes beside a library
      # (<tt>NAME.bundle.dSYM/Contents/Resources/DWARF/NAME.bundle</tt>),
      # which bear its name and are not one.
      DEBUG = %r{\.dSYM/}

      # The entries of what the build wrote into +gem_dir+, the folder it
      # built +package+ in, with paths relative to it: each file or link
      # the package does not hold as it is there (+holds?+ of each
      # package: for a gem from a server, the same bytes; for a git or
      # path gem, whose build copied its folder keeping times, the same
      # size and time, so that only what the build wrote is read). Git's
      # files, such as a submodule's <tt>.git</tt>, are never the
      # build's.
      #
      # Of a CMake build tree the build left (Fledge::GemFolder#build_tree?),
      # such as Lota's <tt>ext/lota/build</tt>, only what Ruby may load
      # (::loaded) is the gem's, and the rest is never read, unless
      # +whole+: the build tree of a path gem inside the project, whose
      # files the project ships whole.
      def self.of(package, gem_dir, whole: false)
        copy = GemFolder.new(gem_dir)
        wrote = copy.paths.reject { |path| package.holds?(path, copy) }
        trees, rest = wrote.partition { |path| !whole && copy.build_tree?(path) }
        outside = copy.entries(rest).reject { |entry| entry.type == :directory }
        folders = package.spec.require_paths
        candidates = trees.select { |path| path.match?(LIBRARY) || folders.any? { |folder| path.start_with?("#{folder}/") } }
        inside = copy.entries(candidates).reject { |entry| entry.type == :directory }
        outside + (loaded(outside + inside, folders) & inside)
      end

      # Those of +entries+, from ::of, that Ruby may load: each in one of
      # +folders+, the gem's require paths, and each shared library
      # elsewhere, but a build tree's copy of one the build installed in a
      # require path, byte for byte, which Ruby loads from there.
      def self.loaded(entries, folders)
        inside = entries.select { |entry| folders.any? { |folder| entry.path.start_with?("#{folder}/") } }
        installed = inside.map { |entry| entry.content.to_s }
        entries.select do |entry|
          inside.include?(entry) ||
            (entry.path.match?(LIBRARY) && !entry.path.match?(DEBUG) && !installed.include?(entry.content.to_s))
        end
      end
    end
  end
end
