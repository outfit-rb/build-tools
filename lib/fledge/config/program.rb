# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require_relative "../error"

module Fledge
  class Config
    # One of the programs a project's <tt>fledge.kdl</tt> names with a
    # +program+ node.
    #
    # A project can have several ways in that share one codebase: a
    # command-line game, a terminal UI, and a GUI that all open the same
    # save. Each is a program of its own, with a kind and a name, but they
    # ship as one folder with one runtime, one copy of the project, and
    # one set of gems.
    #
    # This class reads one +program+ node: its value, the program's path,
    # which it needs, and its <tt>name=</tt>, <tt>kind=</tt>,
    # <tt>identifier=</tt>, and <tt>icon=</tt>, which mean for the
    # program what the nodes of those names mean for an app. It refuses a
    # property it does not know, and a path that leaves the project.
    #
    # Use it through Fledge::Config#programs.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl:
    #   #   program "gui/main.rb" kind=windowed identifier="com.example.MyGame"
    #   #   program "bin/cli"
    #   program = Fledge::Config.load("path/to/project").programs.last
    #   program.path # => "bin/cli"
    #   program.name # => "cli"
    #   program.kind # => nil
    #--
    # SPDX-SnippetEnd
    #++
    class Program < Data.define(:path, :name, :kind, :identifier, :icon)
      ##
      # :attr_reader: path
      # The program's file, relative to the project's root, with
      # <tt>/</tt> between folders.

      ##
      # :attr_reader: name
      # The program's name: the one <tt>fledge.kdl</tt> gives, or else,
      # for a console program, its file's name without the extension,
      # the command someone types. A windowed program with no name is
      # +nil+ here, and Fledge::App gives it the project's name, which is
      # what the Dock, the Start menu, and the window list show.

      ##
      # :attr_reader: kind
      # One of Config::KINDS, or +nil+ for +console+.

      ##
      # :attr_reader: identifier
      # The program's reverse-DNS identifier, or +nil+ for none.

      ##
      # :attr_reader: icon
      # The path of the program's icon files without their extension, or
      # +nil+ for none (Config#icon).

      # The properties a program may have.
      PROPERTIES = %w[name kind identifier icon].freeze

      # How a +program+ node is written.
      EXAMPLE = 'program "bin/cli"'

      # The program the +program+ +node+ describes. Raises Fledge::Error,
      # naming the file and the line, when it does not give one path, or
      # gives a property Fledge does not know or a value it cannot take.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   # fledge.kdl:
      #   #   program "bin/cli"
      #   node = Fledge::Config::Document.read("path/to/project/fledge.kdl").one("program")
      #   Fledge::Config::Program.from(node).name # => "cli"
      #--
      # SPDX-SnippetEnd
      #++
      def self.from(node)
        node.only(properties: PROPERTIES)
        path = path(node)
        kind = Config.kind(node.text_property("kind", "kind=windowed"), node, "kind=")
        new(
          path:,
          name: node.text_property("name", 'name="cool"') || (File.basename(path, ".*") unless kind == "windowed"),
          kind:,
          identifier: Config.identifier(node.text_property("identifier", 'identifier="com.example.CoolApp"'), node, "identifier="),
          icon: Config.icon(node.text_property("icon", 'icon="icons/app"'), node, "icon=")
        )
      end

      # The program's path: its node's one value, a string relative to the
      # project's root, with <tt>/</tt> between folders, none of them
      # empty, <tt>.</tt>, or <tt>..</tt>, and no space or line break at
      # either end, which <tt>fledge.cfg</tt> could not hold.
      private_class_method def self.path(node) # :nodoc:
        value = node.one(EXAMPLE)
        unless value.is_a?(String) && !value.strip.empty?
          node.refuse("program takes the program's file in the project, such as #{EXAMPLE}, not #{Node.shown(value)}")
        end
        return value if Config.inside?(value)

        node.refuse("program's path, #{value.inspect}, must name a file in the project, with / between folders, such as #{EXAMPLE}")
      end

      # Whether the program opens its own windows.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::Config.load("test/fixtures/programs").programs.first.windowed? # => true
      #--
      # SPDX-SnippetEnd
      #++
      def windowed?
        kind == "windowed"
      end
    end
  end
end
