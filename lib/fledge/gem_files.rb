# frozen_string_literal: true

require_relative "entry"

module Fledge
  # The files of a git or path gem's folder that the linkage check reads,
  # and that an app ships.
  #
  # Under <tt>bundle exec</tt> a git gem runs from Bundler's checkout of
  # its repository, and a path gem from its folder, so its Ruby can read
  # any file there, whether the gemspec lists it or not, such as data it
  # opens through <tt>__dir__</tt>. A repository also holds what no gem
  # loads: tests, the compiled fixtures some tests read, and the trees
  # builds left. Judging every compiled file in the folder refused such a
  # gem, though it runs wherever the app goes (Fledge's own repository,
  # whose test/fixtures/binaries link libraries on purpose, among them).
  #
  # This module judges the files the gemspec lists, which are all a
  # RubyGems install of the gem holds, and every file under its require
  # paths, which Ruby loads whether the gemspec lists it or not; a gemspec
  # that lists no files, or a require path of the folder itself, leaves
  # the whole folder to judge. An app ships every file of the folder but
  # what a cleaner could take away without the app noticing (#shipped,
  # #copies): a CMake build tree, and a copy of a library that the
  # gem's compiled files load from elsewhere in the folder.
  #
  # Use it for Fledge::GitPackage#gem_files and Fledge::PathPackage#gem_files.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   Fledge::GemFiles.of(spec, { "lib/a.rb" => "", "test/fixture.so" => "" }).keys # => ["lib/a.rb"]
  #--
  # SPDX-SnippetEnd
  #++
  module GemFiles
    # Of +files+ (paths relative to the gem's folder, and contents), those
    # the gem whose Gem::Specification is +spec+ holds as a gem.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::GemFiles.of(package.spec, package.contents)
    #--
    # SPDX-SnippetEnd
    #++
    def self.of(spec, files)
      keeping = keeper(spec)
      keeping ? files.select { |path, _| keeping.call(path) } : files
    end

    # A test of a path, true of those the gem holds: the gemspec lists it,
    # or it is under a require path. +nil+ when the gem holds the whole
    # folder.
    private_class_method def self.keeper(spec)
      folders = spec.require_paths.reject { |path| File.absolute_path?(path) }.map { |path| File.join(path, "") }
      return nil if spec.files.empty? || folders.include?("./")

      listed = spec.files.to_set
      -> (path) { listed.include?(path) || folders.any? { |folder| path.start_with?(folder) } }
    end

    # Of +paths+ (relative to the gem's folder), those the gem whose
    # Gem::Specification is +spec+ holds as a gem, as #of keeps them.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::GemFiles.kept(spec, ["lib/a.rb", "test/fixture.so"]) # => ["lib/a.rb"]
    #--
    # SPDX-SnippetEnd
    #++
    def self.kept(spec, paths)
      keeping = keeper(spec)
      keeping ? paths.select { |path| keeping.call(path) } : paths
    end

    # The paths of the files and links of a git or path gem's folder
    # +folder+ (a Fledge::GemFolder) that an app ships, sorted: every one
    # but those in a CMake build tree (Fledge::GemFolder#build_tree?) that
    # the gem whose Gem::Specification is +spec+ does not hold (#kept),
    # with each of +always+ the folder has (such as the gemspec Bundler
    # finds the gem by).
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::GemFiles.shipped(spec, Fledge::GemFolder.new("vendor/lota"), always: ["lota.gemspec"])
    #   # => ["data/shader.glsl", "lib/lota.rb", "lota.gemspec", "vendor/love/src/love.cpp"]
    #--
    # SPDX-SnippetEnd
    #++
    def self.shipped(spec, folder, always: [])
      paths = folder.paths
      held = kept(spec, paths) | (paths & always)
      paths.reject { |path| folder.build_tree?(path) && !held.include?(path) }.sort
    end

    # The paths in the git or path gem's folder +folder+ (a
    # Fledge::GemFolder) of the copies of the libraries at +libraries+
    # (those its compiled files load, Fledge::Linkage#libraries), which an
    # app leaves out: each file or link of the same name as a library, or
    # as a link on the way to it, elsewhere in the folder, as in a
    # dependency's build tree beside the library it installed, and each
    # link that leads to such a copy. A file the gem whose
    # Gem::Specification is +spec+ holds (#kept) is never a copy.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::GemFiles.copies(spec, Fledge::GemFolder.new("vendor/lota"), ["tmp/dependencies/installdir/lib/libSDL3.so.0"])
    #   # => ["tmp/dependencies/SDL3-3.2.10/build/libSDL3.so.0", "tmp/dependencies/SDL3-3.2.10/build/libSDL3.so.0.2.10"]
    #--
    # SPDX-SnippetEnd
    #++
    def self.copies(spec, folder, libraries)
      loaded = libraries.flat_map { |path| link_chain(folder.root, path, []) }
      names = loaded.map { |path| File.basename(path) }
      others = folder.paths - loaded - kept(spec, folder.paths)
      found = others.select { |path| names.include?(File.basename(path)) }
      loop do
        leading = others.select { |path| !found.include?(path) && found.include?(lead(folder.root, path)) }
        return found.sort if leading.empty?

        found += leading
      end
    end

    # Where the link at +path+ in the folder +root+ leads, relative to it,
    # or +nil+ for a file.
    private_class_method def self.lead(root, path)
      full = File.join(root, path)
      Pathname(File.dirname(path)).join(File.readlink(full)).cleanpath.to_s if File.symlink?(full)
    end

    # The entries of libraries that a git or path gem's compiled files load
    # from its folder +folder+ (a Fledge::GemFolder): the files at +paths+
    # (relative to it), and, for each that is a link, every link and the
    # file it leads to, as a library found by its soname is a link to the
    # file that holds it, with the folders above them. A path the folder does not hold, and a link
    # that leads out of it, add nothing beyond the link itself, as the app
    # carries only the folder's files.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::GemFiles.library_entries(Fledge::GemFolder.new("vendor/lota"), ["tmp/lib/libSDL3.so.0"]).map(&:path)
    #   # => ["tmp", "tmp/lib", "tmp/lib/libSDL3.so.0", "tmp/lib/libSDL3.so.0.2.5"]
    #--
    # SPDX-SnippetEnd
    #++
    def self.library_entries(folder, paths)
      folder.entries(paths.flat_map { |path| link_chain(folder.root, path, []) }.uniq)
    end

    # +path+, then each path that a link on the way from it leads to, as
    # long as it is in the folder and not one that came before.
    private_class_method def self.link_chain(folder, path, seen)
      full = File.join(folder, path)
      return [] unless File.symlink?(full) || File.file?(full)
      return [path] unless File.symlink?(full) && !seen.include?(path)

      target = Pathname(File.dirname(path)).join(File.readlink(full)).cleanpath.to_s
      return [path] if Pathname(target).absolute? || target.split("/").first == ".."

      [path, *link_chain(folder, target, [*seen, path])]
    end
  end
end
