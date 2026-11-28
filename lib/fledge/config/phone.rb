# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require_relative "../error"

module Fledge
  class Config
    # What a project's <tt>fledge.kdl</tt> says in its +ios+ or +android+
    # node about the project <tt>fledge ios project</tt> or <tt>fledge
    # android project</tt> writes.
    #
    # Fledge writes each phone's project afresh on every build,
    # so a change made to it by hand lasts until the next build. Some apps
    # need one all the same: a game whose SDL3 owns the main loop needs
    # SDL's <tt>main.m</tt> on iOS and SDL's Activity on Android, which no
    # gem's <tt>extconf.rb</tt> can supply. Vlissides' Generation Gap
    # keeps such files apart from the ones a generator writes, so that
    # writing again loses nothing.
    #
    # This class reads one phone's node: its +host+, a folder in the
    # project whose files Fledge copies over the project it writes, and on
    # Android its +host-libraries+, the native libraries the host's own
    # Gradle dependencies add to the app, which a gem's library may need
    # though no file Fledge reads holds them (MobileProject::AndroidLinkage).
    # It refuses a node it does not know, and a path that leaves the
    # project. Whether the folder exists is for that phone's build to
    # check, so a desktop build, which ignores these nodes, never needs it.
    #
    # Use it through Fledge::Config#ios and Fledge::Config#android.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl:
    #   #   ios {
    #   #       host "host/ios"
    #   #   }
    #   Fledge::Config.load("path/to/project").ios.host # => "host/ios"
    #--
    # SPDX-SnippetEnd
    #++
    class Phone < Data.define(:host, :host_libraries)
      ##
      # :attr_reader: host
      # The folder of the project's own files for the phone's project,
      # relative to the project's root, with <tt>/</tt> between folders,
      # or +nil+ for none.

      ##
      # :attr_reader: host_libraries
      # The file names of the native libraries the app's host adds to an
      # Android app through its own Gradle dependencies, once each: empty
      # on iOS, and when the node lists none.

      # The nodes each phone's node may hold in its braces.
      NODES = { "ios" => %w[host].freeze, "android" => %w[host host-libraries].freeze }.freeze

      # A name Android's package installer extracts from an APK's
      # <tt>lib/ABI/</tt> for an app that is not debuggable: +lib+, the
      # characters it takes in a file name, and <tt>.so</tt>
      # (ValidLibraryPathLastSlash and isFilenameSafe in AOSP's
      # <tt>libs/androidfw/ApkParsing.cpp</tt>, lines 36 to 84). A host's
      # library of any other name never reaches the phone's library
      # folder, so no library of the app could load it there.
      LIBRARY = /\Alib[A-Za-z0-9_+,=.-]*\.so\z/

      # What the +phone+'s +node+ says, where +phone+ is +ios+ or
      # +android+, or +nil+ when there is no such node. Raises
      # Fledge::Error, naming the file and the line, when its braces hold
      # a node Fledge does not know or a value it cannot take.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   # fledge.kdl:
      #   #   ios {
      #   #       host "host/ios"
      #   #   }
      #   node = Fledge::Config::Document.read("path/to/project/fledge.kdl").one("ios")
      #   Fledge::Config::Phone.from(node, "ios").host # => "host/ios"
      #--
      # SPDX-SnippetEnd
      #++
      def self.from(node, phone)
        return nil if node.nil?

        nodes = node.only(children: NODES.fetch(phone)).block("#{phone} { host \"host/#{phone}\" }")
        new(host: host(nodes.one("host"), phone),
          host_libraries: nodes.matching("host-libraries", LIBRARY, 'host-libraries "libSDL3.so"',
            "a name Android extracts from an APK: name a library lib*.so, with no folder") || [])
      end

      # The host's folder at +node+: a string, relative to the project's
      # root, as a program's path is (Config.inside?), or +nil+ when there
      # is no such node.
      private_class_method def self.host(node, phone) # :nodoc:
        example = "host \"host/#{phone}\""
        value = node&.text(example)
        return value if value.nil? || Config.inside?(value)

        node&.refuse("#{phone}'s host, #{value.inspect}, must name a folder in the project, with / between folders, such as #{example}")
      end
    end
  end
end
