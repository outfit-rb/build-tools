# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require_relative "../error"

module Fledge
  class Config
    # What a project's <tt>fledge.kdl</tt> says in its +macos+ node: the
    # build number of its macOS app, and the libraries from the
    # developer's computer that the app carries.
    #
    # A macOS app has two versions in its <tt>Info.plist</tt>:
    # +CFBundleShortVersionString+, the one people see, and
    # +CFBundleVersion+, the build, which the App Store and an updater
    # such as Sparkle compare to tell one upload or download from the
    # next. Fledge derives both from the app's +version+ (Fledge::MacBundle),
    # so two builds of one version cannot differ; +build+ sets the second,
    # as Tauri's <tt>bundleVersion</tt> and Briefcase's +build+ do.
    #
    # A gem's compiled file may link a library the developer installed
    # with a package manager, such as Homebrew's SDL, which no Mac has
    # from Apple. +carried-libraries+ names each library the app is to
    # carry from this computer, by the file name the compiled files give
    # it, as the +linux+ node's +system-libraries+ names the
    # distribution's: the developer chooses every library the app
    # distributes, and its license is the developer's to honor
    # (Fledge::CarriedLibraries).
    #
    # This class reads the node's braces: its +build+, one to three whole
    # numbers between periods, Apple's rule for +CFBundleVersion+, and
    # its +carried-libraries+, file names that end in <tt>.dylib</tt>.
    #
    # Use it through Fledge::Config#macos.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl:
    #   #   macos {
    #   #       build "1.2.3"
    #   #       carried-libraries "libSDL3.0.dylib"
    #   #   }
    #   Fledge::Config.load("path/to/project").macos.build             # => "1.2.3"
    #   Fledge::Config.load("path/to/project").macos.carried_libraries # => ["libSDL3.0.dylib"]
    #--
    # SPDX-SnippetEnd
    #++
    class Macos < Data.define(:build, :carried_libraries)
      ##
      # :attr_reader: build
      # The app's +CFBundleVersion+, or +nil+ for the one Fledge derives
      # from its version.

      ##
      # :attr_reader: carried_libraries
      # The file names of the libraries the app carries from this
      # computer, or none.

      # The nodes the node's braces may hold.
      NODES = %w[build carried-libraries].freeze

      # A library's file name as a Mach-O file names it, less its folder:
      # letters, digits, and <tt>. _ + -</tt>, ending in <tt>.dylib</tt>.
      LIBRARY = /\A[A-Za-z0-9_+-][A-Za-z0-9._+-]*\.dylib\z/

      # A +CFBundleVersion+: one to three whole numbers between periods,
      # as Apple's Information Property List reference requires.
      BUILD = /\A[0-9]+(?:\.[0-9]+){0,2}\z/

      # What the +macos+ +node+ says, or +nil+ when there is no such node.
      # Raises Fledge::Error, naming the file and the line, when its
      # braces hold a node Fledge does not know or a value it cannot take.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   # fledge.kdl:
      #   #   macos {
      #   #       build "42"
      #   #       carried-libraries "libSDL3.0.dylib"
      #   #   }
      #   node = Fledge::Config::Document.read("path/to/project/fledge.kdl").one("macos")
      #   Fledge::Config::Macos.from(node).build             # => "42"
      #   Fledge::Config::Macos.from(node).carried_libraries # => ["libSDL3.0.dylib"]
      #--
      # SPDX-SnippetEnd
      #++
      def self.from(node)
        return nil if node.nil?

        nodes = node.only(children: NODES).block('macos { build "42" }')
        new(build: build(nodes.one("build")),
          carried_libraries: nodes.matching("carried-libraries", LIBRARY, 'carried-libraries "libSDL3.0.dylib"',
            "a library's name as compiled files give it, with no folder") || [])
      end

      # The build at +node+: a string of BUILD's form, or +nil+ when there
      # is no such node.
      private_class_method def self.build(node) # :nodoc:
        return nil if node.nil?

        value = node.only.one('build "42"')
        node.refuse("build takes a string; quote it, as in build \"#{value}\"") if value.is_a?(Numeric)
        value = node.text('build "42"')
        return value if value.match?(BUILD)

        node.refuse("build must be one to three whole numbers between periods, as Apple's CFBundleVersion is, " \
          "such as \"42\" or \"1.2.3\", not #{value.inspect}")
      end
    end
  end
end
