# frozen_string_literal: true

require_relative "../entry"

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
      # built +package+ in, with paths relative to it: each file the
      # package does not have, or whose bytes differ from the package's
      # (a path gem's own copy of what the build wrote there, compiled by
      # its developer for their Ruby). A path gem's copy holds its whole
      # folder (PathPackage#copy_to), so a file there whose bytes are the
      # folder's, or a link that leads where the folder's does, is the
      # developer's. Neither git's files, such as a
      # submodule's <tt>.git</tt> in a git gem's copy, which a git or path
      # gem ships without, nor a path gem's evaluated gemspec, which
      # Fledge wrote into its copy, is the build's.
      def self.of(package, gem_dir)
        own = package.gem_files.merge(package.contents)
        path = package if package.is_a?(PathPackage)
        Entry.walk(gem_dir, prune: -> (folder) { File.basename(folder) == ".git" }).reject do |entry|
          content = entry.content.to_s
          entry.type == :directory || own[entry.path] == content || File.basename(entry.path) == ".git" ||
            (path && (entry.path == path.gemspec || developers?(path, entry, content)))
        end
      end

      # Whether +entry+ of +package+'s copy, whose bytes are +content+, is
      # as the folder it was copied from holds it.
      def self.developers?(package, entry, content)
        (entry.type == :symlink) ? package.original_link(entry.path) == entry.link : package.original(entry.path) == content
      end
      private_class_method :developers?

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
