# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "fileutils"
require "rubygems"

class RuntimeBuilder
  # What a runtime leaves out of the Ruby it is made from: what
  # no running Ruby code reads, and what a standard Ruby does not
  # install.
  module Pruning
    # The bundled gems of the Ruby whose source is the folder +source+, as
    # its gems/bundled_gems lists them. A Ruby built from source keeps
    # these, not runtime/sources.yml's list, which is for the prebuilt
    # Rubies a runtime copies: a later snapshot of Ruby's master may
    # bundle a gem that list lacks, and pruning by it would remove one.
    def self.bundled_gems(source)
      File.foreach(File.join(source, "gems", "bundled_gems")).filter_map { |line| line[/\A[^#\s]+/] }
    end

    # Removes, from a copy of a Ruby's lib/ruby at +ruby+, what no running
    # Ruby code reads, and what a standard Ruby 4.1 does not install.
    # Returns the names of the executables of the gems it removed, for
    # prune_bin. +bundled+ names Ruby's bundled gems, from
    # runtime/sources.yml or from the Ruby's source (bundled_gems). Each
    # removal, and why no app can miss it:
    #
    # [*.dSYM] macOS debug symbols, read by debuggers and crash reporters,
    #          never by Ruby.
    # [*.a, *.h, pkgconfig] Static libraries, the C headers of gems'
    #          extensions, and pkg-config files under lib/ruby, for
    #          compiling against Ruby; Ruby code never loads them, and mkmf
    #          reads none of them. (The static libruby beside lib/ruby,
    #          which mkmf links against, stays: Unix#copy_ruby.) Ruby's own headers, in include/ beside lib/ruby, stay:
    #          require "mkmf", which some gems do at run time for
    #          MakeMakefile#find_executable, aborts without ruby/ruby.h
    #          (mkmf.rb, "can't find header files for ruby").
    # [gems/4.1.0+5/doc] RDoc and ri documentation, read by the rdoc and ri
    #          tools a developer runs, never by an app's requires.
    # [portable_ruby_gems.rb, and gems no standard Ruby installs] rv-ruby's and
    #          jdx/ruby's own additions (a load-path helper for their executables, and
    #          bootsnap and msgpack): a standard Ruby 4.1, and
    #          RubyInstaller's, has none of them, so an app that worked
    #          under ruby never needed them. Gems that are neither default
    #          gems nor in +bundled+ go, with their specification, cache,
    #          build information, and extensions.
    #
    # Everything else stays: the standard library, every default and
    # bundled gem, each gem's executables, the .gem cache (gem pristine and
    # Gem::Specification#cache_file read it), build information, plugins,
    # and C extensions.
    def self.prune(ruby, bundled)
      FileUtils.rm_rf(Dir.glob(File.join(ruby, "**", "*.dSYM")))
      FileUtils.rm_f(Dir.glob(File.join(ruby, "*", "*", "portable_ruby_gems.rb")))
      FileUtils.rm_f(Dir.glob(File.join(ruby, "**", "*.{a,h}")))
      FileUtils.rm_rf(Dir.glob(File.join(ruby, "**", "pkgconfig")))
      Dir.glob(File.join(ruby, "gems", "*")).flat_map { |gems| prune_gems(gems, bundled) }
    end

    # Removes the documentation, and every gem that is neither a default
    # gem nor one of +bundled+, from the gem folder +gems+. Returns the
    # removed gems' executables.
    def self.prune_gems(gems, bundled)
      FileUtils.rm_rf(File.join(gems, "doc"))
      prune_jruby(gems)
      Dir.glob(File.join(gems, "specifications", "*.gemspec")).flat_map do |path|
        spec = Gem::Specification.load(path) or raise "#{path} is not a gem specification"
        next [] if bundled.include?(spec.name)

        remove_gem(gems, spec.full_name)
        spec.executables
      end
    end

    def self.remove_gem(gems, full_name)
      FileUtils.rm_f(File.join(gems, "specifications", "#{full_name}.gemspec"))
      FileUtils.rm_rf(File.join(gems, "gems", full_name))
      FileUtils.rm_f(File.join(gems, "cache", "#{full_name}.gem"))
      FileUtils.rm_f(File.join(gems, "build_info", "#{full_name}.info"))
      FileUtils.rm_rf(Dir.glob(File.join(gems, "extensions", "*", "*", full_name)))
    end

    # Files of CRuby's gems that only JRuby reads, by gem: nkf's ext/java,
    # the Java sources of JRuby's nkf, which CRuby never compiles or loads
    # (nkf.gemspec builds them only for the java platform, and ext/nkf is
    # CRuby's). They are EPL-2.0 OR LGPL-2.1-or-later, the only copyleft
    # text in a runtime besides license data (runtime/licenses.yml).
    JRUBY_ONLY = { "nkf" => "ext/java/" }.freeze

    # Removes JRUBY_ONLY's files from the gem folder +gems+: from each
    # gem's installed folder, and from its .gem in the cache, which holds
    # them too (GemRepack.repack).
    def self.prune_jruby(gems)
      JRUBY_ONLY.each do |name, folder|
        Dir.glob(File.join(gems, "gems", "#{name}-*", folder)).each { |path| FileUtils.rm_rf(path) }
        Dir.glob(File.join(gems, "cache", "#{name}-*.gem")).each { |path| GemRepack.repack(path, folder) }
      end
    end

    # Strips the debug sections from each extension under +ruby+, a
    # lib/ruby folder, with +builder+'s strip: no running code reads them
    # and no link does, and on Linux, where Ruby's C is compiled with
    # DWARF, they are most of each file. macOS keeps its debug
    # information in .dSYM folders, which prune removes, so a Mac's
    # extensions are not stripped.
    def self.strip_extensions(builder, ruby)
      Dir.glob(File.join(ruby, "**", "*.so")).each { |extension| builder.run("strip", "--strip-debug", extension) }
    end

    # Strips the debug information from the static libruby +library+ with
    # +builder+'s strip -S, which GNU's strip and Apple's both take for
    # debug information only, and leaves each object's code, data,
    # symbols, and relocations, everything a link reads, and the archive's
    # index. mkmf links against it (Unix#copy_static_libruby).
    def self.strip_libruby(builder, library)
      builder.run("strip", "-S", library)
    end

    # Removes from +bin+ the executables of gems prune removed, which
    # would fail without their gem.
    def self.prune_bin(bin, executables)
      executables.each { |name| FileUtils.rm_f(File.join(bin, name)) }
    end

    # Removes, from a copy of RubyInstaller's tree at +tree+, what no
    # running Ruby code reads, as prune does for lib\ruby, and
    # RubyInstaller's own tools for setting up a developer's computer:
    #
    # [share\] Ruby's HTML documentation and ri data, for the rdoc and ri
    #          tools.
    # [lib\*.a but Ruby's DLL's, lib\pkgconfig] Static libraries and
    #          pkg-config files, for compiling against Ruby. Ruby's headers
    #          (include\) stay, as prune says, and so does the import
    #          library of Ruby's DLL (lib\*.dll.a), which mkmf links the
    #          test program of every have_func, have_library, and try_link
    #          against ($(LIBRUBYARG), mkmf.rb, link_config), so that an
    #          app's own running mkmf works.
    # [packages\, ridk_use\, bin\ridk.cmd, bin\ridk.ps1,
    #          bin\setrbvars.cmd, bin\startmenu.rb] The MSYS2 keyring and
    #          ridk, which install and select MSYS2 compilers for a
    #          developer, and the scripts that set up a developer's shell
    #          and the Start menu; they work only beside an installed
    #          RubyInstaller and MSYS2.
    #
    # Every program and DLL stays (ruby.exe and rubyw.exe for RbConfig.ruby
    # and Gem.ruby, and the DLLs some extension's manifest names), and so
    # do the gems' command-line wrappers (gem.cmd, bundle.bat, ...) and
    # RubyInstaller's own Ruby library in site_ruby.
    def self.prune_windows(tree, bundled)
      FileUtils.rm_rf(%w[share packages ridk_use lib/pkgconfig].map { |path| File.join(tree, path) })
      FileUtils.rm_f(Dir.glob(File.join(tree, "lib", "*.a")) - Dir.glob(File.join(tree, "lib", "*.dll.a")))
      FileUtils.rm_f(%w[ridk.cmd ridk.ps1 setrbvars.cmd startmenu.rb].map { |name| File.join(tree, "bin", name) })
      prune_bin(File.join(tree, "bin"), prune(File.join(tree, "lib", "ruby"), bundled))
    end
  end
end
