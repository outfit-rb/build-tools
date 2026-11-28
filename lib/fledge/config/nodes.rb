# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require_relative "../error"

module Fledge
  class Config
    # The nodes at one level of a project's <tt>fledge.kdl</tt>: the
    # file's own, or those in one node's braces (Config::Node#children).
    #
    # A node of most names takes one value, and is refused when the level
    # has it twice, since the second would quietly undo the first. A node
    # that takes a list, such as +installers+, adds its values to the list
    # each time the level has it (#strings), and a node that describes one
    # of several things, such as +program+, may come any number of times
    # (#every).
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
    #   #   installers dmg
    #   #   installers nsis appimage
    #   nodes = Fledge::Config::Document.read("path/to/project/fledge.kdl")
    #   nodes.text("name", 'name "Cool App"')                # => "Cool App"
    #   nodes.strings("installers", "installers dmg nsis") # => ["dmg", "nsis", "appimage"]
    #--
    # SPDX-SnippetEnd
    #++
    class Nodes < Data.define(:list, :file)
      ##
      # :attr_reader: list
      # The nodes, each a Config::Node, in the order the file gives them.

      ##
      # :attr_reader: file
      # The path of the file the nodes were read from.

      # The nodes themselves, once each is named in +names+. Raises
      # Fledge::Error, at the line of the first that is not, saying what
      # +owner+, the node whose braces hold them, takes, or for the file's
      # own nodes, what Fledge knows.
      def known(names, owner = nil)
        unknown = list.find { |node| !names.include?(node.name) }
        return self unless unknown

        unknown.refuse(unknown_message(unknown.name, names, owner))
      end

      # The node named +name+, or +nil+ when there is none. Raises
      # Fledge::Error, at the line of the second, when there are two.
      def one(name)
        first, second = every(name)
        second&.refuse("#{name} is given twice, and takes one value; the first is on line #{first&.line}")
        first
      end

      # Every node named +name+, in order.
      def every(name)
        list.select { |node| node.name == name }
      end

      # The one string of the node named +name+ (Config::Node#text), or
      # +nil+ when there is no such node.
      def text(name, example)
        one(name)&.text(example)
      end

      # The strings of every node named +name+ (Config::Node#strings), as
      # one list, or +nil+ when there is no such node.
      def strings(name, example)
        nodes = every(name)
        nodes.flat_map { |node| node.strings(example) } unless nodes.empty?
      end

      # The strings of every node named +name+, as #strings gives them,
      # each once, or +nil+ when there is no such node. Raises
      # Fledge::Error, at the line of the node that has it, for a string
      # that does not match +rule+, saying it is not +what+, and
      # suggesting +example+.
      def matching(name, rule, example, what)
        every(name).each do |node|
          wrong = node.strings(example).find { |value| !value.match?(rule) }
          node.refuse("#{name} has #{wrong.inspect}, which is not #{what}; write them as #{example}") if wrong
        end
        strings(name, example)&.uniq
      end

      # +true+ or +false+, the value of the node named +name+
      # (Config::Node#flag), or +nil+ when there is no such node.
      def flag(name, example)
        one(name)&.flag(example)
      end

      private def unknown_message(name, names, owner)
        return "Fledge does not know the node #{name}. It knows #{Node.sentence(names)}." unless owner
        return "#{owner} takes no nodes in braces, and has #{name}" if names.empty?

        "#{owner} takes no node #{name}; it takes #{Node.sentence(names)}"
      end
    end
  end
end
