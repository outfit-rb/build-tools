# frozen_string_literal: true

require "fileutils"
require "rubygems"
require_relative "entry"
require_relative "evaluation"
require_relative "error"
require_relative "gem_files"
require_relative "gem_folder"
require_relative "gem_package"

module Fledge
  # A gem from git, installed as Bundler installs one, so a built app's
  # Bundler finds it.
  #
  # Bundler does not install a git gem into RubyGems' own folders. It
  # keeps its checkout of the locked revision in
  # <tt>GEM_DIR/bundler/gems/SCOPE</tt>, with every gemspec evaluated, and
  # at run time reads the gemspecs there (Bundler::Source::Git, its
  # #install_path and #load_spec_files, at Bundler 4.0.20): the lockfile
  # names the revision, so no git is needed. A git gem's extensions are
  # compiled there too, into <tt>GEM_DIR/bundler/gems/extensions</tt>
  # (Fledge::NativeBuild).
  #
  # This class is the checkout Fledge::GitCheckout made, seen as one gem:
  # its specification, the files in its own folder (where its gemspec
  # is), and the entries that put that folder where Bundler keeps it in
  # the checkout. Only the gem's folder ships, not the rest of the
  # repository: a repository holds more than its gems (Ferro's holds its
  # own tooling, and symbolic links a Windows .zip cannot hold), and
  # Bundler finds a gem by its gemspec, in its folder, alone. Of the
  # folder, every file the gem's Ruby could read under
  # <tt>bundle exec</tt> ships (Fledge::GemFiles). It answers the
  # questions Fledge::GemPackage answers for a gem from a gem server.
  #
  # Use it for each git gem an app ships.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   package = Fledge::GitPackage.new(git_gem, checkouts.checkout(git_gem))
  #   package.installed_path("lib/ruby/gems/4.1.0+5")
  #   # => "lib/ruby/gems/4.1.0+5/bundler/gems/Ferro-21a106d0c0d6/gems/idna"
  #--
  # SPDX-SnippetEnd
  #++
  class GitPackage
    # The gem's Gem::Specification, as its evaluated gemspec says.
    attr_reader :spec

    # The checkout, a folder of the locked revision.
    attr_reader :checkout

    # The gem's folder in the checkout, relative to it, such as
    # <tt>gems/idna</tt>, or <tt>.</tt> for a gem at the repository's top.
    attr_reader :folder

    # The gem's gemspec in the checkout, relative to it.
    attr_reader :gemspec

    # Reads +gem+ (a Fledge::GitGem) from +checkout+. Raises Fledge::Error
    # when the checkout holds no gemspec of that name, or one of another
    # version than the lockfile's.
    def initialize(gem, checkout)
      @gem = gem
      @checkout = checkout
      specs = Dir.glob(gem.glob, base: checkout).filter_map do |relative|
        spec = Evaluation.to_stderr { Gem::Specification.load(File.join(checkout, relative)) }
        [relative, spec] if spec&.name == gem.name
      end
      relative, @spec = specs.first || raise(Error, "#{gem.uri} at #{gem.revision} holds no gemspec of #{gem.name} " \
        "(#{gem.glob}). Run bundle lock, then build again.")
      unless @spec.version.to_s == gem.version
        raise Error, "#{gem.uri} at #{gem.revision} holds #{gem.name} #{@spec.version}, but the lockfile locks #{gem}. " \
          "Run bundle lock, then build again."
      end
      @gemspec = relative.to_s
      @folder = File.dirname(@gemspec)
      @files = GemFolder.new(File.join(checkout, @folder))
    end

    # The folder Bundler keeps the checkout in (Fledge::GitGem#scope).
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   package.scope # => "Ferro-21a106d0c0d6"
    #--
    # SPDX-SnippetEnd
    #++
    def scope
      @gem.scope
    end

    # What keeps the gem from running on a runtime whose Ruby is
    # +ruby_version+, as sentences, or none.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   package.problems(ruby_version: "4.1.0") # => []
    #--
    # SPDX-SnippetEnd
    #++
    def problems(ruby_version:)
      GemPackage.ruby_problems(spec, ruby_version)
    end

    # Whether the gem has an extension to compile.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   package.extensions? # => true
    #--
    # SPDX-SnippetEnd
    #++
    def extensions?
      !spec.extensions.empty?
    end

    # Where the checkout goes in a built app whose gem folder is
    # +gem_dir+: Bundler's <tt>bundler/gems/SCOPE</tt>.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   package.checkout_path("lib/ruby/gems/4.1.0+5") # => "lib/ruby/gems/4.1.0+5/bundler/gems/Ferro-21a106d0c0d6"
    #--
    # SPDX-SnippetEnd
    #++
    def checkout_path(gem_dir)
      "#{gem_dir}/bundler/gems/#{scope}"
    end

    # Where the gem's own folder is in a built app whose gem folder is
    # +gem_dir+.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   package.installed_path("lib/ruby/gems/4.1.0+5") # => "lib/ruby/gems/4.1.0+5/bundler/gems/Ferro-21a106d0c0d6/gems/idna"
    #--
    # SPDX-SnippetEnd
    #++
    def installed_path(gem_dir)
      (folder == ".") ? checkout_path(gem_dir) : "#{checkout_path(gem_dir)}/#{folder}"
    end

    # The entries that put the files of the gem's folder of the checkout
    # where Bundler keeps them, in the gem folder +gem_dir+: those an app
    # ships (Fledge::GemFiles.shipped), its gemspec, which Bundler finds it
    # by, among them, without git's own files.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   package.entries("lib/ruby/gems/4.1.0+5").first.path # => "lib/ruby/gems/4.1.0+5/bundler/gems/Ferro-21a106d0c0d6/gems/idna"
    #--
    # SPDX-SnippetEnd
    #++
    def entries(gem_dir)
      top = installed_path(gem_dir)
      files = @files.entries(GemFiles.shipped(spec, @files, always: [File.basename(gemspec)]))
      [Entry.directory(top), *files.map { |entry| entry.with(path: "#{top}/#{entry.path}") }]
    end

    # Makes +destination+ a copy of the checkout, the whole repository's
    # files without git's (Fledge::GemFolder#copy_to), as Bundler keeps a
    # git gem's checkout: a gem's build may need files from outside its own
    # folder. Returns +destination+.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   package.copy_to("tmp/bundler/gems/Ferro-21a106d0c0d6") # => "tmp/bundler/gems/Ferro-21a106d0c0d6"
    #--
    # SPDX-SnippetEnd
    #++
    def copy_to(destination)
      FileUtils.rm_rf(destination)
      ((folder == ".") ? @files : GemFolder.new(checkout)).copy_to(destination)
    end

    # Whether the gem's folder holds the file or link at +path+ of +copy+
    # (a Fledge::GemFolder of the gem's folder in the copy #copy_to made)
    # as it is there (Fledge::GemFolder#same?), so that its build did not
    # write it (Fledge::NativeBuild::BuiltFiles).
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   package.holds?("lib/idna.rb", Fledge::GemFolder.new("tmp/copy/gems/idna")) # => true
    #--
    # SPDX-SnippetEnd
    #++
    def holds?(path, copy)
      @files.same?(path, copy)
    end

    # The paths in the gem's folder of the copies of the libraries at
    # +libraries+ that its compiled files load (Fledge::GemFiles.copies),
    # which the app leaves out.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   package.copies(["tmp/installdir/lib/libSDL3.so.0"]) # => ["tmp/SDL3/build/libSDL3.so.0"]
    #--
    # SPDX-SnippetEnd
    #++
    def copies(libraries)
      GemFiles.copies(spec, @files, libraries)
    end

    # The entries, with paths relative to the gem's folder, of the libraries
    # at +paths+ in it that the gem's compiled files load, which
    # #entries leaves out as the gemspec does not list them, and what
    # their links lead to (Fledge::GemFiles.library_entries).
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   package.library_entries(["tmp/lib/libSDL3.so.0"]).map(&:path)
    #   # => ["tmp", "tmp/lib", "tmp/lib/libSDL3.so.0", "tmp/lib/libSDL3.so.0.2.5"]
    #--
    # SPDX-SnippetEnd
    #++
    def library_entries(paths)
      GemFiles.library_entries(@files, paths)
    end

    # Every file in the gem's own folder, by its path in that folder, and
    # its bytes.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   package.contents.keys.first # => "CHANGELOG.md"
    #--
    # SPDX-SnippetEnd
    #++
    def contents
      @contents ||= @files.files.to_h { |path| [path, @files.read(path)] }
    end

    # What the linkage check reads of #contents: the files the gemspec
    # lists and those under the gem's require paths (Fledge::GemFiles),
    # reading no other.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   package.gem_files.keys.grep(%r{\Atest/}) # => []
    #--
    # SPDX-SnippetEnd
    #++
    def gem_files
      GemFiles.kept(spec, @files.files).to_h { |path| [path, @files.read(path)] }
    end

    # Every file of the gem's folder in the checkout, by its path in the
    # folder, as a proc that reads its bytes (Fledge::GemFolder#loadable):
    # the files a compiled file of the gem may load from outside its
    # gemspec's (Fledge::Linkage).
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   package.folder_files["lib/idna.rb"].call # => "require \"idna/version\"\n"
    #--
    # SPDX-SnippetEnd
    #++
    def folder_files
      @files.loadable
    end
  end
end
