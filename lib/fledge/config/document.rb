# frozen_string_literal: true

require_relative "../error"
require_relative "node"
require_relative "nodes"

module Fledge
  class Config
    # A project's <tt>fledge.kdl</tt>, read as a {KDL 2}[https://kdl.dev]
    # document into Config::Node values.
    #
    # The +kdl+ gem parses the text, through its public interface
    # (<tt>KDL.parse</tt>), and a message about a node names it by its
    # path (Config::Node), since the gem's nodes carry no line. It works
    # around none of the gem's faults: the gem's refusal is the refusal,
    # and so is a refusal of a text the gem raises a Ruby exception for.
    # The gem loads with the first file this class reads, so a build of a
    # project with no <tt>fledge.kdl</tt> loads none of it.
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
    #   nodes.list.last.where  # => "path/to/project/fledge.kdl: kind"
    #   nodes.list.last.values # => ["windowed"]
    #--
    # SPDX-SnippetEnd
    #++
    class Document
      # The nodes of the file at +path+, a Config::Nodes. Raises
      # Fledge::Error, naming the file and the line, when the file is not
      # UTF-8, or is not KDL 2, and the line and column too for the gem's
      # own refusal; and naming the node when it has a type annotation.
      def self.read(path)
        # The kdl gem, and the gems it loads, load with the first file
        # read, so that a build of a project with no fledge.kdl runs on
        # Ruby's standard library alone, as on a computer whose Ruby has
        # none of Fledge's gems installed.
        require "kdl"
        text = File.binread(path).force_encoding(Encoding::UTF_8)
        broken = text.lines.index { |line| !line.valid_encoding? }
        raise Error, "#{path}:#{broken + 1}: #{File.basename(path)} must be UTF-8 text, and this line is not" if broken

        Nodes.new(list: parse(text, path).map { |node| convert(node, path) }, file: path)
      end

      # The gem's nodes for +text+, read from +path+.
      private_class_method def self.parse(text, path) # :nodoc:
        ::KDL.parse(text, version: 2, parse_types: false).nodes
      rescue ::KDL::ParseError => e
        said = e.message.delete_suffix(" (#{e.line}:#{e.column})")
        hint = said.include?("cannot be a literal") ? "; KDL 2 writes true, false, and null as #true, #false, and #null" : ""
        raise Error, "#{path}:#{e.line}: this is not KDL 2: #{said} at column #{e.column}#{hint}"
      rescue => e
        raise Error, "#{path}: this is not KDL 2: the kdl gem could not read it (#{e.class}: #{e.message})"
      end

      # The Config::Node for the gem's +node+, read from the file at
      # +path+, held by the nodes of +trail+.
      private_class_method def self.convert(node, path, trail = []) # :nodoc:
        values = node.arguments.map(&:value)
        subject = Node.subject(node.name, values)
        converted = Node.new(name: node.name, trail:, values:, properties: node.properties.transform_values(&:value),
          children: Nodes.new(list: node.children.map { |child| convert(child, path, [*trail, subject]) }, file: path), file: path)
        typed = [node, *node.arguments, *node.properties.values].find(&:type)
        converted.refuse("has the type annotation (#{typed.type}), which nothing in #{File.basename(path)} takes; leave it out") if typed
        converted
      end
    end
  end
end
