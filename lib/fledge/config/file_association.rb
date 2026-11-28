# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require_relative "../error"

module Fledge
  class Config
    # One of the kinds of file or folder a windowed app opens, as its
    # <tt>fledge.kdl</tt> gives each with a +file-association+ node.
    #
    # A person opens a document with the app that made it, or drops a
    # folder on the app that shows it. Each system learns which app opens
    # what from the app itself: macOS from the document types in its
    # bundle's <tt>Info.plist</tt>, Windows from registry entries its
    # setup program writes, and a Linux desktop from the MIME types in its
    # desktop entry. Tauri's bundler and electron-builder take the same
    # list (+fileAssociations+, with +ext+, +name+, +role+, +mimeType+,
    # and on macOS content types) and write it in those places.
    #
    # This class reads one node: its value, the name it needs, which each
    # system shows as the kind of document; its <tt>role=</tt>, +viewer+
    # or +editor+; and what it covers, in its braces: +extensions+,
    # without the dot, as Windows and macOS know a file; +mime-types+, as
    # a Linux desktop knows one; +content-types+, Apple's uniform type
    # identifiers, such as <tt>public.png</tt>; or <tt>folders=#true</tt>,
    # for folders, in a node of its own. A node for a file type of the
    # app's own, which no other program defines, says
    # <tt>defines-type=#true</tt>, with the type's one MIME type and its
    # extensions: a Linux desktop finds a file's MIME type from its name
    # only in a type's definition, and the app then carries one
    # (Fledge::DesktopEntry).
    #
    # Use it through Fledge::Config#file_associations.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl:
    #   #   file-association "Project folder" folders=#true
    #   #   file-association "Project archive" {
    #   #       extensions zip
    #   #       mime-types "application/zip"
    #   #   }
    #   #   file-association "Lota game" defines-type=#true {
    #   #       extensions lota
    #   #       mime-types "application/x-lota-game"
    #   #   }
    #   folder, archive, game = Fledge::Config.load("path/to/project").file_associations
    #   folder.folders       # => true
    #   archive.extensions   # => ["zip"]
    #   archive.role         # => "viewer"
    #   archive.defines_type # => false
    #   game.defines_type    # => true
    #--
    # SPDX-SnippetEnd
    #++
    class FileAssociation < Data.define(:name, :role, :extensions, :mime_types, :content_types, :folders, :defines_type)
      ##
      # :attr_reader: name
      # What a person calls these documents, such as <tt>"Project
      # archive"</tt>.

      ##
      # :attr_reader: role
      # One of ROLES: +viewer+, an app that reads them, or +editor+, one
      # that also writes them.

      ##
      # :attr_reader: extensions
      # The files' extensions, without the dot, such as <tt>["zip"]</tt>.

      ##
      # :attr_reader: mime_types
      # The files' MIME types, such as <tt>["application/zip"]</tt>.

      ##
      # :attr_reader: content_types
      # The files' uniform type identifiers on macOS, such as
      # <tt>["public.zip-archive"]</tt>.

      ##
      # :attr_reader: folders
      # Whether the entry is for folders, and not files.

      ##
      # :attr_reader: defines_type
      # Whether the files are of a type the app defines, which no other
      # program does: its one MIME type, given its extensions.

      # The properties a node may have.
      PROPERTIES = %w[role folders defines-type].freeze

      # What the app does with these documents, as macOS's
      # CFBundleTypeRole names it: +viewer+, the default, or +editor+.
      ROLES = %w[viewer editor].freeze

      # An extension, without the dot: letters, digits, and <tt>_ + -</tt>.
      EXTENSION = /\A[A-Za-z0-9][A-Za-z0-9_+-]*\z/

      # A MIME type: a type and a subtype of RFC 6838's restricted names.
      MIME_TYPE = %r{\A[A-Za-z0-9][A-Za-z0-9!^_.+-]*/[A-Za-z0-9][A-Za-z0-9!^_.+-]*\z}

      # A uniform type identifier: two or more parts between dots, of
      # letters, digits, and hyphens, as Apple's reverse-DNS names are.
      CONTENT_TYPE = /\A[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+\z/

      # The lists a node may give in its braces, each with its rule, an
      # example, and what each of its values is.
      LISTS = {
        "extensions" => [EXTENSION, "extensions zip txt", "an extension without the dot"],
        "mime-types" => [MIME_TYPE, 'mime-types "application/zip"', "a MIME type"],
        "content-types" => [CONTENT_TYPE, 'content-types "public.zip-archive"', "a uniform type identifier"],
      }.freeze

      # How a +file-association+ node is written.
      EXAMPLE = 'file-association "Project folder" folders=#true'

      # The kind of document the +file-association+ +node+ describes.
      # Raises Fledge::Error, naming the file and the line, when it does
      # not give one name, or gives a property or a node Fledge does not
      # know or a value it cannot take.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   # fledge.kdl:
      #   #   file-association "Project folder" folders=#true
      #   node = Fledge::Config::Document.read("path/to/project/fledge.kdl").one("file-association")
      #   Fledge::Config::FileAssociation.from(node).folders # => true
      #--
      # SPDX-SnippetEnd
      #++
      def self.from(node)
        node.only(properties: PROPERTIES, children: LISTS.keys)
        name = node.one(EXAMPLE)
        unless name.is_a?(String) && !name.strip.empty?
          node.refuse("file-association takes the kind of document a person sees, such as #{EXAMPLE}, not #{Node.shown(name)}")
        end

        lists = LISTS.to_h { |key, (rule, example, what)| [key, node.children.matching(key, rule, example, what) || []] }
        new(name:, role: role(node), extensions: lists.fetch("extensions"), mime_types: lists.fetch("mime-types"),
          content_types: lists.fetch("content-types"), folders: folders(node, lists), defines_type: defines_type(node, lists))
      end

      # The <tt>role=</tt> at +node+, one of ROLES, or +viewer+.
      private_class_method def self.role(node) # :nodoc:
        value = node.text_property("role", "role=editor")
        return "viewer" if value.nil?
        return value if ROLES.include?(value)

        node.refuse("role= must be viewer or editor, not #{value}")
      end

      # Whether +node+ defines its type: +true+ only for one with
      # extensions and one MIME type, which together are a definition.
      private_class_method def self.defines_type(node, lists) # :nodoc:
        return false unless node.flag_property("defines-type")
        return true if lists.fetch("extensions").any? && lists.fetch("mime-types").size == 1

        node.refuse("file-association defines a type, so give it the extensions its files end in and its one MIME type, " \
          "such as extensions game and mime-types \"application/x-game\" in its braces")
      end

      # Whether +node+ is for folders: +true+ only for one that names no
      # files, and a node names folders or some files.
      private_class_method def self.folders(node, lists) # :nodoc:
        value = node.flag_property("folders")
        files = lists.values.any?(&:any?)
        node.refuse("file-association is for folders and files; give the files a file-association of their own") if value && files
        node.refuse("file-association names nothing to open: give it extensions, mime-types, or content-types in its braces, or folders=#true") unless value || files

        value == true
      end
    end
  end
end
