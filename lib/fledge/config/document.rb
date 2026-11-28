# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require_relative "../error"
require_relative "node"
require_relative "nodes"

module Fledge
  class Config
    # A project's <tt>fledge.kdl</tt>, read as a {KDL 2}[https://kdl.dev]
    # document into Config::Node values, each with the line it begins on.
    #
    # The +kdl+ gem parses the text. Its nodes carry no line, which every
    # message about the file names, so this class hands the gem's grammar
    # each name as a String that knows the line it was read from, as
    # setdef's CrossLint does. It also reads three things the gem 2.2.0
    # gets wrong: a space or a comment after a block's closing brace,
    # which the gem refuses though KDL 2 allows it; a block comment with
    # no end, on which the gem's tokenizer reads past the end of the text
    # for ever; and a string that a backslash ends the text in, on which
    # the gem raises a TypeError of Ruby's. The gem loads with the first
    # file this class reads (Document::Parser), so a build of a project
    # with no <tt>fledge.kdl</tt> loads none of it.
    #
    # It refuses a type annotation, such as <tt>(u8)5</tt>, which nothing
    # in the file takes, and a file that is not UTF-8.
    #
    # Use it through Fledge::Config.load.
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
    #   nodes = Fledge::Config::Document.read("path/to/project/fledge.kdl")
    #   nodes.list.last.name   # => "kind"
    #   nodes.list.last.line   # => 2
    #   nodes.list.last.values # => ["windowed"]
    #--
    # SPDX-SnippetEnd
    #++
    class Document
      # The nodes of the file at +path+, a Config::Nodes. Raises
      # Fledge::Error, naming the file and the line, when the file is not
      # UTF-8, is not KDL 2, or gives a value a type annotation.
      def self.read(path)
        # The kdl gem, and the gems it loads, load with the first file
        # read, so that a build of a project with no fledge.kdl runs on
        # Ruby's standard library alone, as on a computer whose Ruby has
        # none of Fledge's gems installed.
        require_relative "document/parser"
        text = File.binread(path).force_encoding(Encoding::UTF_8)
        broken = text.lines.index { |line| !line.valid_encoding? }
        raise Error, "#{path}:#{broken + 1}: #{File.basename(path)} must be UTF-8 text, and this line is not" if broken

        Nodes.new(list: parse(text, path).map { |node| convert(node, path) }, file: path)
      end

      # The gem's nodes for +text+, read from +path+.
      private_class_method def self.parse(text, path) # :nodoc:
        Parser.new.parse(text).nodes
      rescue ::KDL::Error => e
        said = e.message.delete_suffix(" (#{e.line}:#{e.column})")
        hint = said.include?("cannot be a literal") ? "; KDL 2 writes true, false, and null as #true, #false, and #null" : ""
        raise Error, "#{path}:#{e.line}: this is not KDL 2: #{said} at column #{e.column}#{hint}"
      rescue TypeError
        raise Error, "#{path}:#{text.lines.size}: this is not KDL 2: the text ends inside a string"
      end

      # The Config::Node for the gem's +node+, read from the file at
      # +path+.
      private_class_method def self.convert(node, path) # :nodoc:
        name = node.name
        line = name.is_a?(Word) ? name.line : nil
        typed = [node, *node.arguments, *node.properties.values].find(&:type)
        if typed
          raise Error, "#{path}:#{line}: #{name} has the type annotation (#{typed.type}), which nothing in #{File.basename(path)} takes; leave it out"
        end

        Node.new(name: String.new(name), line:, values: node.arguments.map { |value| plain(value.value) },
          properties: node.properties.transform_values { |value| plain(value.value) },
          children: Nodes.new(list: node.children.map { |child| convert(child, path) }, file: path), file: path)
      end

      # A value as Ruby holds it, with a Word made a String.
      private_class_method def self.plain(value) # :nodoc:
        value.is_a?(String) ? String.new(value) : value
      end
    end
  end
end
