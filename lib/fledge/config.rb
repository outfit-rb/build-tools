# frozen_string_literal: true

require "rubygems"
require_relative "error"

module Fledge
  # What a project tells Fledge in its <tt>fledge.kdl</tt>, when it needs
  # to tell it anything.
  #
  # Fledge takes almost everything from the project as it already is: the
  # program from the path you build, the gems from the Gemfile.lock, and
  # the app's name, version, and publisher from the gemspec or the folder.
  # What it cannot know is how the app presents
  # itself to the person who runs it: whether it opens windows or runs in
  # a terminal, the identifier the operating system knows it by, its
  # icon, and its copyright. A project that needs none of
  # it needs no file. Nor can it know which of a project's programs ship
  # together: give each a +program+ node (Config::Program), with its
  # own path, name, kind, identifier, and icon, and they ship as one
  # folder that shares one runtime, one copy of the project, and one set
  # of gems. Nor can it know the files a phone's project needs
  # that no gem supplies, such as SDL3's host for a game whose SDL owns
  # the main loop: name a folder of them in an +ios+ or +android+ node
  # (Config::Phone), and <tt>fledge ios project</tt> or <tt>fledge android
  # project</tt> copies them over the project it writes. Nor
  # can it know which libraries a project's gems may load from a Linux
  # distribution, such as a webview's WebKitGTK: list them in a +linux+
  # node (Config::Linux), and the build accepts them, and a <tt>.deb</tt>
  # depends on them. Nor can it know the package identity of
  # a Windows app's MSIX package, which Partner Center gives an app for
  # the Microsoft Store: name it in a +windows+ node (Config::Windows). Nor
  # can it know which files and folders a
  # windowed app opens: give each kind a +file-association+ node
  # (Config::FileAssociation), and each system offers the app for them.
  # Nor can it know whether the app builds others from itself
  # where nothing else is installed: set +build-tools+, and it carries
  # the tools <tt>fledge build --from</tt> needs.
  #
  # This class reads <tt>fledge.kdl</tt> from the project's root, a
  # {KDL 2}[https://kdl.dev] document (Config::Document), checks each
  # value, and refuses a node or property it does not know, so a typo
  # fails the build instead of being ignored, and says which node. The
  # file also marks its folder as a project's root, for a script with no
  # Gemfile or gemspec of its own. A project whose root holds a
  # <tt>fledge.yml</tt>, the YAML file Fledge read before, is refused,
  # so that what it says is not quietly ignored.
  #
  # Use it through Fledge::App.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   # fledge.kdl:
  #   #   name "Cool App"
  #   #   kind windowed
  #   #   identifier "com.example.CoolApp"
  #   #   icon "icons/app"
  #   config = Fledge::Config.load("path/to/project")
  #   config.name       # => "Cool App"
  #   config.kind       # => "windowed"
  #   config.identifier # => "com.example.CoolApp"
  #--
  # SPDX-SnippetEnd
  #++
  class Config < Data.define(:name, :kind, :identifier, :version, :icon, :publisher, :copyright, :description, :long_description, :homepage, :license_file, :installers, :programs, :ios, :android, :linux, :macos, :windows, :file_associations, :build_tools)
    ##
    # :attr_reader: name
    # The app's name, or +nil+ for the one Fledge makes.

    ##
    # :attr_reader: kind
    # One of KINDS, or +nil+ for +console+.

    ##
    # :attr_reader: identifier
    # The app's reverse-DNS identifier, such as
    # <tt>"com.example.MyCoolApp"</tt>, or +nil+ for none.

    ##
    # :attr_reader: version
    # The app's version, or +nil+ for the gemspec's.

    ##
    # :attr_reader: icon
    # The path of the app's icon files without their extension, relative
    # to the project's root, such as <tt>icons/app</tt> for
    # <tt>icons/app.icns</tt> and the rest (Fledge::Icon), or +nil+ for
    # none.

    ##
    # :attr_reader: publisher
    # Who publishes the app, or +nil+ for the gemspec's authors.

    ##
    # :attr_reader: copyright
    # The app's copyright notice, or +nil+ for none.

    ##
    # :attr_reader: description
    # One line that says what the app does, or +nil+ for none.

    ##
    # :attr_reader: long_description
    # More about the app, in paragraphs, or +nil+ for none.

    ##
    # :attr_reader: homepage
    # The app's web page, an http or https URL, or +nil+ for none.

    ##
    # :attr_reader: license_file
    # The path of the app's license text, UTF-8, relative to the
    # project's root, which a Windows setup program shows before it
    # installs and a <tt>.deb</tt> installs as its copyright file, or
    # +nil+ for none.

    ##
    # :attr_reader: installers
    # The installers to build, from INSTALLERS, or +nil+ for every one a
    # windowed app's targets have.

    ##
    # :attr_reader: programs
    # The project's programs (Config::Program), when it ships several
    # from one folder, or +nil+ for the one program you build.

    ##
    # :attr_reader: ios
    # What <tt>fledge ios project</tt> lays over the project it writes
    # (Config::Phone), or +nil+ for nothing.

    ##
    # :attr_reader: android
    # What <tt>fledge android project</tt> lays over the project it writes
    # (Config::Phone), or +nil+ for nothing.

    ##
    # :attr_reader: linux
    # The libraries the project's gems load from the Linux distribution
    # (Config::Linux), or +nil+ for none.

    ##
    # :attr_reader: macos
    # What a macOS build writes in place of what it derives, its build
    # number (Config::Macos), or +nil+ for nothing.

    ##
    # :attr_reader: windows
    # The package identity of a Windows app's MSIX package
    # (Config::Windows), or +nil+ for none.

    ##
    # :attr_reader: file_associations
    # The files and folders a windowed app opens
    # (Config::FileAssociation), or +nil+ for none.

    ##
    # :attr_reader: build_tools
    # Whether the app carries the tools <tt>fledge build --from</tt> runs
    # that a system lacks, so that it can build an app from itself with
    # no runtime at hand; +nil+ for no.

    # The file's name, in the project's root.
    FILE = "fledge.kdl"

    # The YAML file Fledge read before FILE, which it refuses.
    YAML_FILE = "fledge.yml"

    # Where FILE's nodes are listed, for a message.
    REFERENCE = "https://github.com/setdef/Fledge/blob/trunk/docs/reference/fledge-kdl.md"

    # The nodes the file may hold.
    NODES = %w[
      name
      kind
      identifier
      version
      icon
      publisher
      copyright
      description
      long-description
      homepage
      license-file
      installers
      program
      ios
      android
      linux
      macos
      windows
      file-association
      build-tools
    ].freeze

    # The nodes that, beside +program+ nodes, belong to each program
    # instead.
    PER_PROGRAM = %w[kind identifier icon].freeze

    # The phones whose projects a project's own files may change, each a
    # node of its own (Config::Phone).
    PHONES = %w[ios android].freeze

    # The installers a windowed app may have: a disk image for macOS, an
    # NSIS setup program for Windows, an AppImage for Linux, a
    # <tt>.deb</tt> for Debian and Ubuntu, and an MSIX package for
    # Windows, which the Microsoft Store takes.
    INSTALLERS = %w[dmg nsis appimage deb msix].freeze

    # The installers a windowed app gets when <tt>fledge.kdl</tt> lists
    # none of its own: every one but +deb+, which needs dpkg-deb, a tool
    # not every Linux computer has, so a developer asks for it,
    # and +msix+, which needs the Windows SDK's MakeAppx and a publisher
    # only the developer can name (Config::Windows).
    DEFAULT_INSTALLERS = %w[dmg nsis appimage].freeze

    # The kinds of app: one that runs in a terminal,
    # and one that opens its own windows and shows none.
    KINDS = %w[console windowed].freeze

    # A reverse-DNS identifier: two or more labels of letters, digits, and
    # hyphens, between dots, as Apple's CFBundleIdentifier allows, in at
    # most IDENTIFIER_MAX characters, the most an AppUserModelID holds.
    IDENTIFIER = /\A[A-Za-z0-9][A-Za-z0-9-]*(?:\.[A-Za-z0-9][A-Za-z0-9-]*)+\z/

    # The longest identifier: an AppUserModelID's limit.
    IDENTIFIER_MAX = 128

    # A homepage: an http or https URL, with no white space, quote, or
    # angle bracket.
    HOMEPAGE = %r{\Ahttps?://[^\s<>"]+\z}

    # The configuration of a project with no <tt>fledge.kdl</tt>.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Config.none.name # => nil
    #--
    # SPDX-SnippetEnd
    #++
    def self.none
      new(name: nil, kind: nil, identifier: nil, version: nil, icon: nil, publisher: nil, copyright: nil, description: nil, long_description: nil, homepage: nil, license_file: nil, installers: nil, programs: nil, ios: nil,
        android: nil, linux: nil, macos: nil, windows: nil, file_associations: nil, build_tools: nil)
    end

    # The configuration in +root+/fledge.kdl, or Config.none when there is
    # no such file. Raises Fledge::Error, naming the file and the line,
    # when it is not KDL 2 (Config::Document), or holds a node Fledge does
    # not know or a value of the wrong kind; and, naming the file, for a
    # root that holds a <tt>fledge.yml</tt>, the YAML file Fledge read
    # before, which would otherwise be ignored.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Config.load("examples/hello").identifier # => "com.setdef.fledge.Hello"
    #--
    # SPDX-SnippetEnd
    #++
    def self.load(root)
      yaml = File.join(root, YAML_FILE)
      raise Error, "#{yaml}: Fledge reads #{FILE}, a KDL 2 document, and not this file; write what it says as #{FILE}'s nodes, which #{REFERENCE} lists, and delete it" if File.file?(yaml)

      path = File.join(root, FILE)
      return none unless File.file?(path)

      from(Document.read(path), path)
    end

    private_class_method def self.from(nodes, path) # :nodoc:
      nodes.known(NODES)
      programs = programs(nodes, path)
      kind = text(nodes, "kind", "kind windowed") { |value, node| kind(value, node) }
      windowed = programs ? programs.any?(&:windowed?) : kind == "windowed"
      windows = Windows.from(nodes.one("windows"))
      new(
        name: text(nodes, "name", 'name "Cool App"'),
        kind:,
        identifier: text(nodes, "identifier", 'identifier "com.example.CoolApp"') { |value, node| identifier(value, node) },
        version: version(nodes.one("version")),
        icon: text(nodes, "icon", 'icon "icons/app"') { |value, node| icon(value, node) },
        publisher: text(nodes, "publisher", 'publisher "Example, Inc."'),
        copyright: text(nodes, "copyright", 'copyright "© 2026 Example, Inc."'),
        description: text(nodes, "description", 'description "Keeps your notes"') { |value, node| description(value, node) },
        long_description: text(nodes, "long-description", 'long-description "Cool App keeps your notes."'),
        homepage: text(nodes, "homepage", 'homepage "https://example.com/cool-app"') { |value, node| homepage(value, node) },
        license_file: text(nodes, "license-file", 'license-file "LICENSE.txt"') { |value, node| file(value, node, 'license-file "LICENSE.txt"') },
        installers: installers(nodes, windowed, windows),
        programs:,
        ios: Phone.from(nodes.one("ios"), "ios"),
        android: Phone.from(nodes.one("android"), "android"),
        linux: Linux.from(nodes.one("linux")),
        macos: Macos.from(nodes.one("macos")),
        windows:,
        file_associations: file_associations(nodes, windowed),
        build_tools: nodes.flag("build-tools", "build-tools #true")
      )
    end

    # The configuration of +program+, one of #programs: its name, kind,
    # identifier, and icon, with the project's version, publisher,
    # copyright, and installers, and no programs of its own.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   config = Fledge::Config.load("test/fixtures/programs")
    #   config.for_program(config.programs.first).kind # => "windowed"
    #--
    # SPDX-SnippetEnd
    #++
    def for_program(program)
      with(name: program.name, kind: program.kind, identifier: program.identifier, icon: program.icon, programs: nil)
    end

    # The libraries the project's gems load from the system on +os+
    # (Fledge::Platform#os): on +linux+, glibc's or musl's, those its
    # +linux+ node lists (Config::Linux), and none elsewhere.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   config = Fledge::Config.load("examples/libui_app")
    #   config.system_libraries("linux").first # => "libgtk-3.so.0"
    #   config.system_libraries("darwin") # => []
    #--
    # SPDX-SnippetEnd
    #++
    def system_libraries(os)
      return [] unless os == "linux"

      linux&.system_libraries || []
    end

    # The typelibs the project's gems load from the system on +os+
    # (Fledge::Platform#os), as #system_libraries answers for libraries:
    # on +linux+, those its +linux+ node lists (Config::Linux), and
    # none elsewhere.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl: linux { system-typelibs "GdkPixbuf-2.0" }
    #   config.system_typelibs("linux")  # => ["GdkPixbuf-2.0"]
    #   config.system_typelibs("darwin") # => []
    #--
    # SPDX-SnippetEnd
    #++
    def system_typelibs(os)
      return [] unless os == "linux"

      linux&.system_typelibs || []
    end

    # The relationships a <tt>.deb</tt> for +os+ (Fledge::Platform#os)
    # adds to its +Depends+ for what the app's own Ruby opens: on
    # +linux+, those its +linux+ node lists (Config::Linux), and none
    # elsewhere.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl: linux { deb-depends "libgtk-4-1" "libadwaita-1-0" }
    #   config.deb_depends("linux")  # => ["libgtk-4-1", "libadwaita-1-0"]
    #   config.deb_depends("darwin") # => []
    #--
    # SPDX-SnippetEnd
    #++
    def deb_depends(os)
      return [] unless os == "linux"

      linux&.deb_depends || []
    end

    # The libraries from this computer that the project's app carries on
    # +os+ (Fledge::Platform#os): on +darwin+, those its +macos+ node
    # lists (Config::Macos), and none elsewhere.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   config = Fledge::Config.load("test/fixtures/carried_libraries")
    #   config.carried_libraries("darwin") # => ["libgreet.1.dylib", "libpunct.1.dylib"]
    #   config.carried_libraries("linux")  # => []
    #--
    # SPDX-SnippetEnd
    #++
    def carried_libraries(os)
      return [] unless os == "darwin"

      macos&.carried_libraries || []
    end

    # Whether the project's builds for +os+ (Fledge::Platform#os) build on
    # each platform's copyleft runtime (ADR 108): on +linux+ and
    # +windows+, as that system's node says (Config::Linux,
    # Config::Windows), and never elsewhere, since no other system has
    # one.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Config.none.copyleft_runtime?("linux")  # => false
    #   Fledge::Config.none.copyleft_runtime?("darwin") # => false
    #--
    # SPDX-SnippetEnd
    #++
    def copyleft_runtime?(os)
      { "linux" => linux, "windows" => windows }[os]&.copyleft_runtime || false
    end

    # The programs the +program+ nodes describe, or +nil+ for none:
    # with names and identifiers no two share, at most one windowed, and
    # no kind, identifier, or icon node beside them, which belong to each
    # program.
    private_class_method def self.programs(nodes, path) # :nodoc:
      list = nodes.every("program")
      return nil if list.empty?

      misplaced = PER_PROGRAM.filter_map { |name| nodes.one(name) }.first
      misplaced&.refuse("belongs to each program, since the project has program nodes; write it as #{misplaced.name}= on the program it describes")

      programs = list.map { |node| Program.from(node) }
      unique(programs.select(&:name), path, "named") { |program| program.name.to_s }
      unique(programs.select(&:identifier), path, "identified as") { |program| program.identifier.to_s }
      windowed = programs.select(&:windowed?)
      return programs if windowed.size < 2

      raise Error, "#{path}: #{windowed.map(&:path).join(' and ')} are both windowed, and a project has one windowed program; " \
        "build another on its own, with fledge build #{windowed.last&.path}"
    end

    # Refuses two of +programs+ for which the block gives the same text,
    # ignoring case, as Windows' and macOS's file systems do.
    private_class_method def self.unique(programs, path, what, &value) # :nodoc:
      programs.group_by { |program| value.call(program).downcase }.each_value do |same|
        next if same.size < 2

        raise Error, "#{path}: #{same.map(&:path).join(' and ')} are both #{what} #{value.call(same.first)}; give each its own"
      end
    end

    # The one string of the node named +name+ in +nodes+, or +nil+ when
    # there is none, checked by the block, which takes the string and the
    # node, when there is one.
    private_class_method def self.text(nodes, name, example) # :nodoc:
      node = nodes.one(name)
      value = node&.text(example)
      return value unless value && node && block_given?

      yield value, node
    end

    # The icon's path without an extension, as Briefcase's +icon+ is,
    # given at +node+, or as the property +term+ of it. One that ends in an icon's extension, as
    # 0.0.1.pre.7's one PNG did, is refused with what to write instead.
    def self.icon(value, node, term = nil) # :nodoc:
      node.refuse(said_of(term, "names the icon's files, and a file's path holds no NUL character, not #{value.inspect}")) if value&.include?("\0")
      return value if value.nil?

      node.refuse(said_of(term, "must name the icon's files in the project, with / between folders, such as #{term ? 'icon=' : 'icon '}\"icons/app\", not #{value.inspect}")) unless inside?(value)
      return value unless value.match?(/\.(?:png|icns|ico)\z/i)

      base = value.sub(/\.[^.]+\z/, "")
      node.refuse(said_of(term, "names the icon's files without an extension, such as #{term ? 'icon=' : 'icon '}#{base.inspect} " \
        "for #{base}.icns, .ico, and -16.png to -512.png"))
    end

    # +predicate+, said of the property +term+ (such as <tt>kind=</tt>)
    # when there is one, and else of the node whose refusal it is.
    def self.said_of(term, predicate) # :nodoc:
      term ? "#{term} #{predicate}" : predicate
    end

    # The one-line description +value+: a desktop entry's +Comment+ and a
    # <tt>.deb</tt>'s synopsis are one line (Debian Policy 5.6.13).
    private_class_method def self.description(value, node) # :nodoc:
      return value unless value.match?(/[\r\n]/)

      node.refuse("must be one line; put the rest in long-description")
    end

    # The homepage +value+: an http or https URL with no space or angle
    # bracket, as Debian Policy 5.6.23 asks of a <tt>.deb</tt>'s
    # +Homepage+.
    private_class_method def self.homepage(value, node) # :nodoc:
      return value if value.match?(HOMEPAGE)

      node.refuse("must be an http or https URL with no spaces, such as \"https://example.com/cool-app\", not #{value.inspect}")
    end

    # The installers to build: a list of INSTALLERS, which may be empty,
    # and only for a +windowed+ app, since a console app gets none; and
    # +msix+ only with a publisher in +windows+.
    private_class_method def self.installers(nodes, windowed, windows) # :nodoc:
      value = nodes.strings("installers", "installers dmg nsis appimage deb")
      return nil if value.nil?

      node = nodes.every("installers").fetch(0)
      unknown = value - INSTALLERS
      node.refuse("has #{unknown.join(', ')}, which Fledge does not build. It builds #{INSTALLERS.join(', ')}.") unless unknown.empty?
      node.refuse("are for a windowed app only; a console app ships as its archive, so leave them out") if !value.empty? && !windowed
      if value.include?("msix") && !windows&.msix_publisher
        node.refuse("has msix, which needs the package's publisher, as windows { msix publisher=\"CN=Example\" }: Partner Center's " \
          "Package/Identity/Publisher for the Microsoft Store, or the subject of the certificate you sign with")
      end

      value.uniq
    end

    # The files and folders the app opens (Config::FileAssociation), only
    # for a +windowed+ app, since only a windowed app has a bundle, a
    # desktop entry, or a setup program to declare them in.
    private_class_method def self.file_associations(nodes, windowed) # :nodoc:
      list = nodes.every("file-association")
      return nil if list.empty?

      associations = list.map { |node| FileAssociation.from(node) }
      return associations if windowed

      list.fetch(0).refuse("is for a windowed app only, since only a windowed app opens files and folders a person gives it; leave it out, or make the app windowed")
    end

    # The path +value+ of a file in the project (Config.inside?), given at
    # +node+, or +nil+. Raises Fledge::Error, suggesting +example+, for
    # any other. Config::Linux reads its files with it too.
    def self.file(value, node, example) # :nodoc:
      return value if value.nil? || inside?(value)

      node.refuse("must name a file in the project, with / between folders, such as #{example}, not #{value.inspect}")
    end

    # Whether +path+ names a file or folder in the project: relative to
    # its root, with <tt>/</tt> between folders, none of them empty,
    # <tt>.</tt>, or <tt>..</tt>, no backslash, line break, or NUL, which
    # no file system's paths hold, and no space at either end.
    # Config::Program and Config::Phone check their paths with it.
    def self.inside?(path) # :nodoc:
      path == path.strip && !path.match?(/[\r\n\\\0]/) && path.split("/", -1).none? { |segment| ["", ".", ".."].include?(segment) }
    end

    # The kind +value+, given at +node+, or as the property +term+ of it: one of KINDS, or +nil+.
    def self.kind(value, node, term = nil) # :nodoc:
      return value if value.nil? || KINDS.include?(value)

      node.refuse(said_of(term, "must be console or windowed, not #{value}"))
    end

    # The reverse-DNS identifier +value+, given at +node+, or as the property +term+ of it, or
    # +nil+.
    def self.identifier(value, node, term = nil) # :nodoc:
      return value if value.nil? || (value.match?(IDENTIFIER) && value.length <= IDENTIFIER_MAX)

      node.refuse(said_of(term, "must be reverse-DNS, such as \"com.example.CoolApp\": letters, digits, and hyphens, " \
        "in two or more parts between dots, in at most #{IDENTIFIER_MAX} characters, not #{value}"))
    end

    # A version at +node+: a string that begins with a number and that
    # RubyGems reads as a version, such as "1.2.3" or "0.1.0.pre.1". KDL
    # reads 1.2 as a number, which would make 1.10 into 1.1, so it must
    # be quoted.
    private_class_method def self.version(node) # :nodoc:
      return nil if node.nil?

      value = node.only.one('version "1.2.3"')
      node.refuse("takes a string; quote it, as in version \"#{value}\"") if value.is_a?(Numeric)
      value = node.text('version "1.2.3"')
      return value if value.match?(/\A\d/) && Gem::Version.correct?(value)

      node.refuse("must be a version that begins with a number, such as \"1.2.3\", not #{value.inspect}")
    end
  end
end

require_relative "config/document"
require_relative "config/file_association"
require_relative "config/linux"
require_relative "config/macos"
require_relative "config/phone"
require_relative "config/program"
require_relative "config/windows"
