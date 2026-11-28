# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require_relative "../error"

module Fledge
  class Config
    # One node of a project's <tt>fledge.kdl</tt>: its name, the line it
    # begins on, its values, its properties, and its children, as KDL 2
    # writes them (Config::Document).
    #
    # Each reader of a part of the file asks a node for what it takes,
    # and the node refuses anything else with Fledge::Error, beginning
    # with the file and the line, so that a typo fails the build and says
    # where it is: #text for one string, #strings for a list of them,
    # #flag for <tt>#true</tt> or <tt>#false</tt>, and #only for the
    # properties and children the node may have.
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
    #   node = Fledge::Config::Document.read("path/to/project/fledge.kdl").one("name")
    #   node.text('name "Cool App"') # => "Cool App"
    #   node.where                   # => "path/to/project/fledge.kdl:1"
    #--
    # SPDX-SnippetEnd
    #++
    class Node < Data.define(:name, :line, :values, :properties, :children, :file)
      ##
      # :attr_reader: name
      # The node's name, such as <tt>"installers"</tt>.

      ##
      # :attr_reader: line
      # The line the node begins on, or +nil+ when it was read from no
      # line.

      ##
      # :attr_reader: values
      # The node's values, in order: each a String, a number, +true+,
      # +false+, or +nil+.

      ##
      # :attr_reader: properties
      # The node's properties, by name.

      ##
      # :attr_reader: children
      # The nodes in the node's braces, a Config::Nodes.

      ##
      # :attr_reader: file
      # The path of the file the node was read from.

      # +value+ as KDL 2 writes it, for a message.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::Config::Node.shown(true)  # => "#true"
      #   Fledge::Config::Node.shown("dmg") # => "\"dmg\""
      #--
      # SPDX-SnippetEnd
      #++
      def self.shown(value)
        case value
        when String then value.inspect
        when true then "#true"
        when false then "#false"
        when nil then "#null"
        else value.to_s
        end
      end

      # +words+ as a sentence lists them: <tt>a</tt>, <tt>a and b</tt>, or
      # <tt>a, b, and c</tt>.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::Config::Node.sentence(%w[build carried-libraries]) # => "build and carried-libraries"
      #--
      # SPDX-SnippetEnd
      #++
      def self.sentence(words)
        return words.join(" and ") if words.size < 3

        "#{words.take(words.size - 1).join(', ')}, and #{words.last}"
      end

      # Where the node is, for a message: the file and the line, such as
      # <tt>fledge.kdl:3</tt>, or the file alone when the node has no line.
      def where
        line ? "#{file}:#{line}" : file
      end

      # Raises Fledge::Error with +message+, after where the node is.
      def refuse(message)
        raise Error, "#{where}: #{message}"
      end

      # The node itself, once it has no property but those in +properties+
      # and no child but those named in +children+. Raises Fledge::Error,
      # at the line of what it refuses, for any other.
      def only(properties: [], children: [])
        unknown = self.properties.keys.find { |key| !properties.include?(key) }
        if unknown
          refuse("#{name} takes no property #{unknown}=#{properties.empty? ? '' : "; it takes #{Node.sentence(properties.map { |key| "#{key}=" })}"}")
        end

        self.children.known(children, name)
        self
      end

      # The node's one value, which may be anything. Raises Fledge::Error,
      # suggesting +example+, for a node with no value or with several.
      def one(example)
        return values.first if values.size == 1

        refuse("#{name} takes one value, such as #{example}, not #{values.size}")
      end

      # The node's one value, a string with more than white space, for a
      # node with no property and no child. Raises Fledge::Error,
      # suggesting +example+, for anything else.
      def text(example)
        value = only.one(example)
        return value if value.is_a?(String) && !value.strip.empty?

        refuse("#{name} takes a string, such as #{example}, not #{Node.shown(value)}")
      end

      # The node's values, every one a string, for a node with no property
      # and no child; empty for a node with no value. Raises
      # Fledge::Error, suggesting +example+, for anything else.
      def strings(example)
        only
        return values.map(&:to_s) if values.all?(String)

        refuse("#{name} takes strings, such as #{example}, not #{Node.shown(values.find { |value| !value.is_a?(String) })}")
      end

      # The node's one value, +true+ or +false+, for a node with no
      # property and no child. Raises Fledge::Error, suggesting +example+,
      # for anything else.
      def flag(example)
        value = only.one(example)
        return value if value.is_a?(TrueClass) || value.is_a?(FalseClass)

        refuse("#{name} takes #true or #false, such as #{example}, not #{Node.shown(value)}")
      end

      # The node's children, for a node with no value, which holds its
      # nodes in braces. Raises Fledge::Error, suggesting +example+, for a
      # node with values.
      def block(example)
        return children if values.empty?

        refuse("#{name} takes no value; write its nodes in braces, such as #{example}")
      end

      # The string at the property +key+, or +nil+ when the node has no
      # such property. Raises Fledge::Error, suggesting +example+, for a
      # value that is not a string with more than white space.
      def text_property(key, example)
        return nil unless properties.key?(key)

        value = properties[key]
        return value if value.is_a?(String) && !value.strip.empty?

        refuse("#{key}= takes a string, such as #{example}, not #{Node.shown(value)}")
      end

      # +true+ or +false+ at the property +key+, or +nil+ when the node has
      # no such property. Raises Fledge::Error for any other value.
      def flag_property(key)
        return nil unless properties.key?(key)

        value = properties[key]
        return value if value.is_a?(TrueClass) || value.is_a?(FalseClass)

        refuse("#{key}= takes #true or #false, such as #{key}=#true, not #{Node.shown(value)}")
      end
    end
  end
end
