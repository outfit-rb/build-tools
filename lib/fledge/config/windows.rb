# frozen_string_literal: true

require_relative "../error"

module Fledge
  class Config
    # What a project's <tt>fledge.kdl</tt> says in its +windows+ node: the
    # package identity of its MSIX package, and how the app comes by
    # Microsoft's Visual C++ runtime.
    #
    # Windows knows an MSIX package by its name and its publisher, a
    # distinguished name such as <tt>CN=Example</tt>: together they
    # make the package family, which updates replace and settings stay
    # with. The publisher must be the subject of the certificate that
    # signs the package, and a package for the Microsoft Store must carry
    # the name and publisher Partner Center reserved for the app, on its
    # Product identity page, which the Store then signs for
    # (Fledge::Msix). No default could be either: a made-up publisher
    # follows the package family for good, as a made-up identifier would.
    # So an app whose +installers+ ask for +msix+ gives its +msix+ node a
    # <tt>publisher=</tt>, as electron-builder's <tt>msix.publisher</tt>
    # and <tt>msix.identityName</tt> are given, and a <tt>name=</tt> when
    # the package's name is not its identifier.
    #
    # A gem's DLL built with Visual Studio needs Microsoft's Visual C++
    # runtime (<tt>vcruntime140.dll</tt>, <tt>msvcp140.dll</tt>), which
    # Windows does not include, and which Microsoft lets only its licensed
    # Visual Studio users distribute, a right Fledge cannot check that a
    # developer holds. So Fledge ships it only when the developer says
    # how, in Microsoft's own words for the two ways
    # (Fledge::Linkage::VISUAL_C_RUNTIME): +local+, copied from the
    # building computer into the app, and +central+, the Visual C++
    # Redistributable installed on each computer the app goes to.
    #
    # An app whose Ruby draws with a framework Microsoft ships as a
    # framework package, such as the Windows App Runtime that WinUI 3
    # needs, has its package depend on that package, which the Microsoft
    # Store or App Installer then installs with it, so that the app
    # carries none of Microsoft's files. A +dependency+ node in the
    # +msix+ node's braces gives each as Microsoft's
    # <tt>PackageDependency</tt> element does (Microsoft Learn,
    # "PackageDependency"): its package's name and publisher, and the
    # oldest version of it that serves. Fledge writes the list into an
    # MSIX package only; the setup program, the <tt>.zip</tt>, and the
    # other installers ignore it. An app that runs from one of those finds
    # the framework only if the computer already has it, and its Ruby
    # decides what to do without it.
    #
    # This class reads the node's braces: its +visual-c-runtime+, one of
    # VISUAL_C_RUNTIME, and its +msix+ node, with its <tt>name=</tt>,
    # three to fifty letters, digits, periods, and hyphens, its
    # <tt>publisher=</tt>, its <tt>allow-unsigned=</tt>, which is
    # <tt>#true</tt> unless the package is signed after the build or by
    # the Store (Fledge::Msix), and a +dependency+ node for each
    # Dependency.
    #
    # Use it through Fledge::Config#windows.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl:
    #   #   windows {
    #   #       visual-c-runtime local
    #   #       msix name="12345Example.CoolApp" publisher="CN=1A2B3C4D-5E6F-7A8B-9C0D-1E2F3A4B5C6D" {
    #   #           dependency "Microsoft.WindowsAppRuntime.2" \
    #   #               publisher="CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US" \
    #   #               min-version="2.7.0.0"
    #   #       }
    #   #   }
    #   Fledge::Config.load("path/to/project").windows.msix_name # => "12345Example.CoolApp"
    #   Fledge::Config.load("path/to/project").windows.msix_dependencies.first.min_version # => "2.7.0.0"
    #   Fledge::Config.load("path/to/project").windows.visual_c_runtime # => "local"
    #--
    # SPDX-SnippetEnd
    #++
    class Windows < Data.define(:msix_name, :msix_publisher, :msix_allow_unsigned, :msix_dependencies, :visual_c_runtime, :copyleft_runtime)
      ##
      # :attr_reader: msix_name
      # The MSIX package's name, or +nil+ for the app's identifier.

      ##
      # :attr_reader: msix_publisher
      # The MSIX package's publisher, a distinguished name, or +nil+ for
      # none.

      ##
      # :attr_reader: msix_allow_unsigned
      # Whether a package Fledge leaves unsigned may be installed with
      # <tt>Add-AppxPackage -AllowUnsigned</tt>: +true+ by default, and
      # +false+ for a package that is signed after the build or by the
      # Microsoft Store.

      ##
      # :attr_reader: msix_dependencies
      # The framework packages the MSIX package depends on, each a
      # Dependency, in the order <tt>fledge.kdl</tt> gives them; empty for
      # none.

      ##
      # :attr_reader: visual_c_runtime
      # How the app comes by Microsoft's Visual C++ runtime when a gem's
      # DLL needs it, one of VISUAL_C_RUNTIME, or +nil+ for not at all, so
      # that fledge build refuses such a gem.

      ##
      # :attr_reader: copyleft_runtime
      # Whether every build for Windows, on every platform of it, builds
      # on that platform's copyleft runtime (Fledge::Runtimes) and on no
      # other; +false+ for its default runtime.

      # A Windows with +copyleft_runtime+ +false+ unless it is given.
      def initialize(copyleft_runtime: false, **values)
        super
      end

      # The nodes the node's braces may hold.
      NODES = %w[visual-c-runtime msix].freeze

      # The properties of the +msix+ node.
      MSIX_PROPERTIES = %w[name publisher allow-unsigned].freeze

      # A framework package an MSIX package depends on, by the three
      # attributes of the manifest's <tt>PackageDependency</tt> that name
      # one (Microsoft Learn, "PackageDependency"): +name+ and
      # +publisher+ as they stand in the <tt>Identity</tt> of the
      # dependency's package, and +min_version+, the oldest version that
      # serves, four numbers between periods.
      class Dependency < Data.define(:name, :publisher, :min_version)
        ##
        # :attr_reader: name
        # The dependency package's name.

        ##
        # :attr_reader: publisher
        # The dependency package's publisher, a distinguished name.

        ##
        # :attr_reader: min_version
        # The oldest version of the package that serves, such as
        # <tt>2.7.0.0</tt>.

        # A version as the manifest's schema wants one (ST_Version): four
        # whole numbers between periods, each from 0 to 65535, with no
        # leading zero.
        VERSION = /\A(?<part>0|[1-9]\d{0,3}|[1-5]\d{4}|6[0-4]\d{3}|65[0-4]\d{2}|655[0-2]\d|6553[0-5])(?:\.\g<part>){3}\z/
      end

      # The ways an app may come by the Visual C++ runtime, as Microsoft's
      # "Deployment in Visual C++" names them: +local+, "library files
      # are installed in your application folder together with the
      # executable file", copied from this computer; and +central+,
      # "library DLL files are installed in the Windows\System32
      # directory" by the Visual C++ Redistributable, which each computer
      # the app goes to has.
      VISUAL_C_RUNTIME = %w[local central].freeze

      # A package's name, as the package manifest's schema allows one
      # (ST_PackageName): three to fifty letters, digits, periods, and
      # hyphens.
      NAME = /\A[A-Za-z0-9.-]{3,50}\z/

      # The longest publisher the package manifest's schema allows
      # (ST_Publisher_2010_v2).
      PUBLISHER_MAX = 8192

      # What the +windows+ +node+ says, or +nil+ when there is no such
      # node. Raises Fledge::Error, naming the file and the node, when its
      # braces hold a node or a property Fledge does not know or a value it
      # cannot take.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   # fledge.kdl:
      #   #   windows {
      #   #       msix publisher="CN=Example"
      #   #   }
      #   node = Fledge::Config::Document.read("path/to/project/fledge.kdl").one("windows")
      #   Fledge::Config::Windows.from(node).msix_publisher # => "CN=Example"
      #--
      # SPDX-SnippetEnd
      #++
      def self.from(node)
        return nil if node.nil?

        nodes = node.only(children: NODES).block("windows { visual-c-runtime central }")
        msix = package_node(nodes.one("msix"))
        new(msix_name: package_name(msix), msix_publisher: package_publisher(msix), msix_allow_unsigned: allow_unsigned(msix),
          msix_dependencies: dependencies(msix), visual_c_runtime: runtime(nodes.one("visual-c-runtime")))
      end

      # The +msix+ +node+, once it has no value, no property but
      # MSIX_PROPERTIES, and no child but +dependency+; +nil+ when there is
      # no such node.
      private_class_method def self.package_node(node) # :nodoc:
        return nil if node.nil?
        return node.only(properties: MSIX_PROPERTIES, children: %w[dependency]) if node.values.empty?

        node.refuse(%(takes no value; write its properties and nodes after it, such as msix publisher="CN=Example"))
      end

      # The <tt>name=</tt> of the +msix+ node: a string of NAME's form, or
      # +nil+.
      private_class_method def self.package_name(msix) # :nodoc:
        value = msix&.text_property("name", 'name="Example.CoolApp"')
        return value if value.nil? || value.match?(NAME)

        msix&.refuse("name= must be 3 to 50 letters, digits, periods, and hyphens, as an MSIX package's name is, " \
          "such as Partner Center's Package/Identity/Name, not #{value.inspect}")
      end

      # The <tt>publisher=</tt> of the +msix+ node: a distinguished name
      # (Windows.publisher?), or +nil+.
      private_class_method def self.package_publisher(msix) # :nodoc:
        value = msix&.text_property("publisher", 'publisher="CN=Example"')
        return value if value.nil? || publisher?(value)

        msix&.refuse("publisher= must be a distinguished name, such as \"CN=Example\": Partner Center's " \
          "Package/Identity/Publisher, or the subject of the certificate you sign with, not #{value.inspect}")
      end

      # Whether +value+ is a distinguished name: at most PUBLISHER_MAX
      # characters that begin with an attribute and its value.
      def self.publisher?(value)
        value.length <= PUBLISHER_MAX && value.match?(/\A[A-Za-z][A-Za-z0-9.]*=\S/)
      end

      # Whether to allow unsigned installs: the <tt>allow-unsigned=</tt>
      # of the +msix+ node, +true+ or +false+, which is +true+ when it is
      # not given.
      private_class_method def self.allow_unsigned(msix) # :nodoc:
        value = msix&.flag_property("allow-unsigned")
        value.nil? || value
      end

      # The +dependency+ nodes in the +msix+ node's braces, each a
      # Dependency, none named twice.
      private_class_method def self.dependencies(msix) # :nodoc:
        return [] if msix.nil?

        entries = msix.children.every("dependency").map { |node| dependency(node) }
        names = entries.map(&:name)
        twice = names.find { |name| names.count(name) > 1 }
        msix.refuse("lists the dependency #{twice} twice, which a package manifest does not allow") if twice

        entries
      end

      # The Dependency the +dependency+ +node+ describes.
      private_class_method def self.dependency(node) # :nodoc:
        example = 'dependency "Microsoft.WindowsAppRuntime.2" publisher="CN=Microsoft Corporation, ..." min-version="2.7.0.0"'
        node.only(properties: %w[publisher min-version])
        name = node.one(example)
        unless name.is_a?(String) && name.match?(NAME)
          node.refuse("takes the name of the dependency package's Identity: 3 to 50 letters, digits, periods, and hyphens, " \
            "such as #{example}, not #{Node.shown(name)}")
        end

        Dependency.new(name:, publisher: dependency_publisher(node, example), min_version: version(node, example))
      end

      # The <tt>publisher=</tt> of the +dependency+ +node+, a
      # distinguished name.
      private_class_method def self.dependency_publisher(node, example) # :nodoc:
        publisher = node.text_property("publisher", example)
        return publisher if publisher && publisher?(publisher)

        node.refuse("publisher= must be the distinguished name the dependency package's Identity has, such as #{example}, " \
          "not #{Node.shown(publisher)}")
      end

      # The <tt>min-version=</tt> of the +dependency+ +node+: four numbers
      # between periods.
      private_class_method def self.version(node, example) # :nodoc:
        value = node.text_property("min-version", example)
        return value if value&.match?(Dependency::VERSION)

        node.refuse("min-version= must be four whole numbers between periods, each at most 65535, such as \"2.7.0.0\", " \
          "not #{Node.shown(value)}")
      end

      # The way at the +visual-c-runtime+ +node+: one of VISUAL_C_RUNTIME,
      # or +nil+ when there is no such node.
      private_class_method def self.runtime(node) # :nodoc:
        value = node&.text("visual-c-runtime central")
        return value if value.nil? || VISUAL_C_RUNTIME.include?(value)

        node&.refuse("must be local, to copy Microsoft's Visual C++ runtime from this computer into " \
          "the app, or central, for computers that have the Visual C++ Redistributable, not #{value.inspect}")
      end
    end
  end
end
