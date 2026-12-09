# frozen_string_literal: true

require "fileutils"
require_relative "app"
require_relative "cache_tag"
require_relative "entry"

module Fledge
  # A git or path gem's folder on this computer, as one walk of it found
  # it, and the bytes of the files a build asks for.
  #
  # A gem's folder can be large: a repository's tests, vendored sources,
  # and the trees its tasks built sit beside the gem, and its
  # <tt>.git</tt> holds every revision. A build asks several questions of
  # the folder (what the linkage check reads, what may be loaded from it,
  # what ships), and a glob or a walk for each visited every folder in
  # it, <tt>.git</tt>'s too, and read files' bytes again for each.
  #
  # This class walks the folder once, the first time it is asked, without
  # entering a <tt>.git</tt> folder or taking a submodule's <tt>.git</tt>
  # file, and without what App::NEVER_SHIPPED lists at its top, which no
  # gem's Ruby reads under <tt>bundle exec</tt> and an app leaves out of a
  # project too. It notes each file and link without reading it, and reads a
  # file's bytes when they are first asked for, and keeps them.
  #
  # Use it for the folder of a Fledge::GitPackage or Fledge::PathPackage.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   folder = Fledge::GemFolder.new("vendor/lota")
  #   folder.paths.first(2) # => ["Gemfile", "LICENSE"]
  #   folder.read("LICENSE") # => "AGPL-3.0-or-later ..."
  #--
  # SPDX-SnippetEnd
  #++
  class GemFolder
    # The name of git's own folder, and of a submodule's file that leads
    # to it, which a gem's folder holds and a build never needs.
    GIT = ".git"

    # The file CMake keeps at the top of each build tree it configures,
    # which marks the folder that holds it as one: a gem's own build's,
    # such as Lota's <tt>ext/lota/build</tt>, or a dependency's.
    BUILD_TREE = "CMakeCache.txt"

    # The folder, on this computer.
    attr_reader :root

    # Notes +root+, which is walked when first asked about.
    def initialize(root)
      @root = root
      @read = {} # : Hash[String, String]
    end

    # The path, relative to the folder, of each file and link in it, less
    # git's and what App::NEVER_SHIPPED lists at the top, sorted.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   folder.paths # => ["ext/lota/extconf.rb", "lib/lota.rb", "lota.gemspec"]
    #--
    # SPDX-SnippetEnd
    #++
    def paths
      found.reject { |_, kind| kind == :directory }.keys
    end

    # The paths of #paths that are files, not links.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   folder.files # => ["lib/lota.rb", "lota.gemspec"]
    #--
    # SPDX-SnippetEnd
    #++
    def files
      found.select { |_, kind| kind == :file }.keys
    end

    # Whether +path+ is a build's output in the folder, or in one: a
    # folder below the top that holds BUILD_TREE, a CMake build tree, or
    # a tag that marks it as made by a tool that can make it again
    # (Fledge::CacheTag), as Cargo tags its +target+.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   folder.build_tree?("ext/lota/build/CMakeFiles/lota.dir/lota.o") # => true
    #   folder.build_tree?("ext/lota/extconf.rb") # => false
    #--
    # SPDX-SnippetEnd
    #++
    def build_tree?(path)
      build_trees.any? { |tree| "#{path}/".start_with?(tree) }
    end

    # Each build output's folder (#build_tree?), with a separator after it.
    private def build_trees
      @build_trees ||= files.filter_map do |file|
        folder = File.dirname(file)
        name = File.basename(file)
        File.join(folder, "") if folder != "." && (name == BUILD_TREE || (name == CacheTag::FILE && CacheTag.tagged?(File.join(root, folder))))
      end
    end

    # The bytes of the file at +path+ in the folder, or of the file a link
    # there leads to, read once.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   folder.read("lib/lota.rb") # => "require \"lota/native\"\n"
    #--
    # SPDX-SnippetEnd
    #++
    def read(path)
      @read[path] ||= File.binread(File.join(root, path))
    end

    # Whether the file or link at +path+ is as the folder +other+ (a
    # GemFolder) holds it at the same path: a link that leads to the same
    # place, or a file of the same size and modification time, as a copy
    # that keeps times (#copy_to) holds a file no one wrote since. Reads
    # neither file.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   folder.same?("lib/lota.rb", Fledge::GemFolder.new("tmp/copy")) # => true
    #--
    # SPDX-SnippetEnd
    #++
    def same?(path, other)
      return false unless found.key?(path)

      mine = File.lstat(File.join(root, path))
      theirs = File.lstat(File.join(other.root, path))
      return link(path) == other.link(path) if mine.symlink? && theirs.symlink?

      mine.file? && theirs.file? && mine.size == theirs.size && mine.mtime == theirs.mtime
    end

    # Where the link at +path+ leads, as the link says it, or +nil+ when
    # the folder has no link there.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   folder.link("vendor/product.env") # => "../fixtures/game/product.env"
    #--
    # SPDX-SnippetEnd
    #++
    def link(path)
      File.readlink(File.join(root, path)) if found[path] == :symlink
    end

    # The entries for +paths+, and for the folders above them, as
    # Entry.at gives them, with each file's bytes read once.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   folder.entries(["lib/lota.rb"]).map(&:path) # => ["lib", "lib/lota.rb"]
    #--
    # SPDX-SnippetEnd
    #++
    def entries(paths)
      Entry.at(root, paths) { |path| read(path) }
    end

    # Makes +destination+ a copy of the folder, without git's files or a
    # build's output (#build_tree?): a CMake build tree, which CMake
    # refuses to configure again anywhere but where it was made, or a
    # folder tagged as one. It keeps links as links and each file's
    # modification time, and returns it.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   folder.copy_to("tmp/copy") # => "tmp/copy"
    #--
    # SPDX-SnippetEnd
    #++
    def copy_to(destination)
      FileUtils.mkdir_p(destination)
      found.each { |path, kind| copy(File.join(root, path), File.join(destination, path), kind) unless build_tree?(path) }
      destination
    end

    # Copies the +kind+ at +source+ to +target+.
    private def copy(source, target, kind)
      case kind
      when :directory then FileUtils.mkdir_p(target)
      when :symlink then File.symlink(File.readlink(source), target)
      else FileUtils.copy_file(source, target, true)
      end
    end

    # Each file of the folder that a loader can open, by its path in the
    # folder, as a proc that reads its bytes: each file, and each link
    # that leads to a file in the folder, as a Linux library is usually
    # found through a link named for its soname. A link to a file outside
    # the folder counts for nothing, since the app carries the link and
    # not the file.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   folder.loadable["tmp/lib/libSDL3.so.0"].call # => "\x7FELF..."
    #--
    # SPDX-SnippetEnd
    #++
    def loadable
      inside = File.join(File.realpath(root), "")
      paths.select { |path| loads?(File.join(root, path), inside) }.to_h { |path| [path, -> { read(path) }] }
    end

    # Whether the file at +full+ is one a loader can open from the folder
    # whose real path, with a separator, is +inside+.
    private def loads?(full, inside)
      File.file?(full) && (!File.symlink?(full) || File.realpath(full).start_with?(inside))
    end

    # Each file, link, and folder under the root, by its path, and its
    # kind, in name order, a folder before what it holds.
    private def found
      @found ||= begin
        kinds = {} # : Hash[String, kind]
        walk("", kinds)
        kinds
      end
    end

    # Notes what the folder +relative+ (relative to the root) holds into
    # +kinds+, and what each folder in it holds.
    private def walk(relative, kinds)
      Dir.children(File.join(root, relative)).sort.each do |name|
        path = relative.empty? ? name : "#{relative}/#{name}"
        next if name == GIT || App::NEVER_SHIPPED.include?(path)

        kinds[path] = kind(File.join(root, path))
        walk(path, kinds) if kinds[path] == :directory
      end
    end

    # The kind of the file at +full+, as Entry names kinds: a link is a
    # link, whatever it leads to.
    private def kind(full)
      if File.symlink?(full) then :symlink
      elsif File.directory?(full) then :directory
      else :file
      end
    end
  end
end
