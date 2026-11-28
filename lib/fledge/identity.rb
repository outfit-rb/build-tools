# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "rubygems"
require_relative "config"
require_relative "error"
require_relative "icon"

module Fledge
  # Who an app says it is, to the operating system and the person who
  # runs it.
  #
  # The name in a Dock, a taskbar, Task Manager, and a Start menu, the
  # icon beside it, the version and publisher in a Properties dialog, and
  # the identifier macOS and Windows check before they let an app send a
  # notification are all the developer's to decide, and
  # whether the app opens windows or runs in a terminal decides which of
  # them each operating system asks for.
  #
  # This class gathers them from the project: what <tt>fledge.kdl</tt>
  # says (Fledge::Config), and otherwise the gemspec's version and
  # authors, and the app's name, as Tauri's bundler takes a product's
  # version from its Cargo.toml. A windowed app needs an identifier, as
  # Tauri, Briefcase, and Flatpak require one, since macOS knows a bundle
  # and Windows an AppUserModelID by it, and no default could be one the
  # developer owns: the build fails, suggesting one.
  #
  # Use it through Fledge::App#identity.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   identity = Fledge::App.at("my_cool_app/exe/my_cool_app").identity
  #   identity.version   # => "0.1.0", the gemspec's
  #   identity.publisher # => "Kerrick Long", its authors
  #   identity.windowed? # => false
  #--
  # SPDX-SnippetEnd
  #++
  class Identity < Data.define(:name, :kind, :identifier, :version, :publisher, :copyright, :icon, :description, :long_description, :homepage, :file_associations, :github_owner)
    ##
    # :attr_reader: name
    # The app's name, as people see it.

    ##
    # :attr_reader: kind
    # +console+ or +windowed+ (Config::KINDS).

    ##
    # :attr_reader: identifier
    # The app's reverse-DNS identifier, or +nil+ for a console app that
    # has none.

    ##
    # :attr_reader: version
    # The app's version, such as <tt>"1.2.3"</tt>.

    ##
    # :attr_reader: publisher
    # Who publishes the app, or +nil+ when nothing says.

    ##
    # :attr_reader: copyright
    # The app's copyright notice, or +nil+ for none.

    ##
    # :attr_reader: icon
    # The app's Fledge::Icon, or +nil+ for none.

    ##
    # :attr_reader: file_associations
    # The files and folders the app opens (Config::FileAssociation),
    # which only a windowed app declares; empty for none.

    ##
    # :attr_reader: github_owner
    # The GitHub account or organization that owns the repository the
    # gemspec's homepage names, or +nil+ when the homepage is not a GitHub
    # repository or there is no gemspec. It shapes #suggestion.

    # An Identity with +github_owner+ +nil+ unless it is given.
    def initialize(github_owner: nil, **fields)
      super
    end

    # The version of an app that names none, and has no gemspec.
    DEFAULT_VERSION = "0.0.0"

    # The identity of the app named +name+ in the project at +root+, from
    # its +config+ and its +gemspec+, if it has one. Raises Fledge::Error
    # for a windowed app with no identifier.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Identity.from(config: Fledge::Config.none, gemspec: nil, name: "Hello", root: "examples/hello").version
    #   # => "0.0.0"
    #--
    # SPDX-SnippetEnd
    #++
    def self.from(config:, gemspec:, name:, root:)
      kind = config.kind || "console"
      authors = gemspec ? gemspec.authors.reject(&:empty?) : [] # : Array[String]
      identity = new(
        name:, kind:, identifier: config.identifier,
        version: config.version || gemspec&.version&.to_s || DEFAULT_VERSION,
        publisher: config.publisher || (authors.empty? ? nil : authors.join(", ")),
        copyright: config.copyright,
        icon: config.icon && Icon.new(base: File.expand_path(config.icon.to_s, root), name: config.icon.to_s),
        description: config.description, long_description: config.long_description, homepage: config.homepage,
        file_associations: config.file_associations || [],
        github_owner: gemspec&.homepage.to_s[%r{\Ahttps?://github\.com/([A-Za-z0-9-]+)/}, 1]
      )
      if identity.identifier.nil? && identity.windowed?
        raise Error, "#{File.join(root, Config::FILE)}: a windowed app needs an identifier, which macOS and Windows know it by: " \
          "a reverse-DNS name of a domain you control, such as identifier #{identity.suggestion.inspect}"
      end

      identity
    end

    # An identifier to suggest to an app that gives none: Flathub's for a
    # project hosted on GitHub (<tt>io.github.OWNER.NAME</tt>), or else an
    # example one (<tt>com.example.NAME</tt>). Each element holds only ASCII
    # letters and digits and starts with a letter, which Android, iOS, and a
    # Linux desktop entry all take, so the owner and the app's name become
    # plain letters where they hold accented ones (<tt>Café</tt> gives
    # +Cafe+) and lose their other characters. An owner left empty, or
    # starting with a digit, gives the example identifier; a name starting
    # with a digit gets +App+ before it, and a name left empty becomes
    # +MyCoolApp+.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Identity.from(config: Fledge::Config.none, gemspec: nil, name: "Hello World", root: "hello").suggestion
    #   # => "com.example.HelloWorld"
    #--
    # SPDX-SnippetEnd
    #++
    def suggestion
      app = ascii_letters_and_digits(name)
      app = app.empty? ? "MyCoolApp" : app.sub(/\A(?=\d)/, "App")
      owner = ascii_letters_and_digits(github_owner.to_s)
      owner.match?(/\A[A-Za-z]/) ? "io.github.#{owner}.#{app}" : "com.example.#{app}"
    end

    # Whether the app opens its own windows and shows no terminal.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   identity.windowed? # => true for kind: windowed
    #--
    # SPDX-SnippetEnd
    #++
    def windowed?
      kind == "windowed"
    end

    # +text+ with each accented letter folded to its plain letter (the
    # combining marks of its canonical decomposition dropped), and then
    # everything outside ASCII letters and digits dropped.
    private def ascii_letters_and_digits(text)
      text.unicode_normalize(:nfkd).gsub(/\p{Mn}/, "").gsub(/[^A-Za-z0-9]/, "")
    end
  end
end
