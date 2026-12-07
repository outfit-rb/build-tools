# frozen_string_literal: true

require_relative "entry"

module Fledge
  # The files of a git or path gem's folder that the linkage check reads,
  # and that an app ships.
  #
  # A git or path gem's build sees its whole folder, and a repository
  # holds more than its gem: tests, vendored sources, the trees other
  # builds left, and the compiled fixtures some tests read, which no
  # install of the gem holds and no Ruby loads. An app ships what
  # <tt>gem install</tt> of the gem would leave, and what its compiled
  # files load from the rest of the folder (#library_entries); judging
  # every compiled file in the folder refused such a gem, though it runs
  # wherever the app goes (Fledge's own repository, whose
  # test/fixtures/binaries link libraries on purpose, among them).
  #
  # This module takes the files the gemspec lists, which are all a
  # RubyGems install of the gem holds, and every file under its require
  # paths, which Ruby loads whether the gemspec lists it or not. A gemspec
  # that lists no files, or a require path of the folder itself, leaves
  # the whole folder to judge.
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

    # The paths in the folder +folder+ of a git or path gem that an app
    # ships of it, sorted: each file or link that #of keeps, and each of
    # +always+ (paths relative to the folder, such as the gemspec Bundler
    # finds the gem by), less git's files.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::GemFiles.shipped(spec, "vendor/lota", always: ["lota.gemspec"]) # => ["lib/lota.rb", "lota.gemspec"]
    #--
    # SPDX-SnippetEnd
    #++
    def self.shipped(spec, folder, always: [])
      keeping = keeper(spec)
      found = Dir.glob("**/*", File::FNM_DOTMATCH, base: folder).select do |relative|
        path = File.join(folder, relative)
        (File.symlink?(path) || File.file?(path)) && !relative.split("/").include?(".git") &&
          (keeping.nil? || keeping.call(relative) || always.include?(relative))
      end
      found.sort
    end

    # The entries of libraries that a git or path gem's compiled files load
    # from its folder +folder+: the files at +paths+ (relative to it), and,
    # for each that is a link, every link and the file it leads to, as a
    # library found by its soname is a link to the file that holds it, with
    # the folders above them. A path the folder does not hold, and a link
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
    #   Fledge::GemFiles.library_entries("vendor/lota", ["tmp/lib/libSDL3.so.0"]).map(&:path)
    #   # => ["tmp", "tmp/lib", "tmp/lib/libSDL3.so.0", "tmp/lib/libSDL3.so.0.2.5"]
    #--
    # SPDX-SnippetEnd
    #++
    def self.library_entries(folder, paths)
      Entry.at(folder, paths.flat_map { |path| link_chain(folder, path, []) }.uniq)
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

    # Every file in the git or path gem's folder +folder+, less git's
    # files, by its path in the folder, with its path on this computer. A
    # link to a file counts as that file, as a loader follows it: a Linux
    # library is usually found through a link named for its soname. A link
    # to a file outside the folder counts for nothing, since the app
    # carries the link and not the file.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::GemFiles.in_folder("vendor/lota")["tmp/lib/libSDL3.so.0"] # => "vendor/lota/tmp/lib/libSDL3.so.0"
    #--
    # SPDX-SnippetEnd
    #++
    def self.in_folder(folder)
      found = {} # : Hash[String, String]
      root = File.join(File.realpath(folder), "")
      Dir.glob("**/*", File::FNM_DOTMATCH, base: folder).each_with_object(found) do |relative, files|
        path = File.join(folder, relative)
        next unless File.file?(path) && !relative.split("/").include?(".git")

        files[relative] = path unless File.symlink?(path) && !File.realpath(path).start_with?(root)
      end
    end
  end
end
