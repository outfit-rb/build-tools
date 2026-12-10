# frozen_string_literal: true

require_relative "archive"
require_relative "error"

module Outfit
  # A desktop platform Outfit builds rubies for, named as RubyGems names it.
  #
  # You already meet RubyGems' platform names in a Gemfile.lock and in
  # precompiled gems: +arm64-darwin+, +x86_64-linux+. The same names say
  # which precompiled gem fits a ruby, so Outfit names its platforms with
  # them. But RubyGems also knows platforms Outfit builds no ruby for, and
  # names the computer you are on in more detail (<tt>arm64-darwin-25</tt>)
  # than a ruby's platform needs.
  #
  # This class holds the platforms Outfit builds rubies for, finds one by
  # name, maps the computer you are on to one, and knows what differs
  # between them, such as the oldest macOS or glibc a ruby runs on.
  #
  # Use it to name the computer a build is for, and the ruby it uses.
  #
  # === Examples
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   Outfit::Platform.find("x86_64-linux").name # => "x86_64-linux"
  #   Outfit::Platform.names # => ["arm64-darwin", "x86_64-linux", "aarch64-linux", "x64-mingw-ucrt"]
  #
  #   # On an Apple Silicon Mac:
  #   Outfit::Platform.local.name # => "arm64-darwin"
  #--
  # SPDX-SnippetEnd
  #++
  class Platform < Data.define(:name)
    # The names of the platforms Outfit builds rubies for, in the order
    # it lists them.
    NAMES = %w[arm64-darwin x86_64-linux aarch64-linux x86_64-linux-musl aarch64-linux-musl x64-mingw-ucrt aarch64-mingw-ucrt].freeze

    # The oldest macOS an arm64-darwin ruby runs on: bin/ruby and
    # libruby are built for it, and no file in the ruby may need a newer
    # one (the build of Ruby sets it). Fledge chose it, before Outfit
    # built its rubies (setdef/Fledge, lib/fledge/platform.rb).
    MACOS_MINIMUM = "26.0"

    # The oldest glibc a Linux ruby runs on: manylinux_2_28's, the image
    # a glibc ruby is built in, as low as a maintained upstream gives it.
    # A ruby's build fails if any of its files needs a newer one.
    GLIBC_MINIMUM = "2.28"

    ##
    # :attr_reader: name
    # The RubyGems platform name, such as <tt>"x86_64-linux"</tt>.

    # The names of every platform Outfit builds rubies for.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Outfit::Platform.names.first # => "arm64-darwin"
    #--
    # SPDX-SnippetEnd
    #++
    def self.names
      NAMES
    end

    # The platform named +name+. Raises Outfit::UsageError, listing the
    # platforms Outfit knows, for any other name.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Outfit::Platform.find("aarch64-linux") # => #<data Outfit::Platform name="aarch64-linux">
    #--
    # SPDX-SnippetEnd
    #++
    def self.find(name)
      return new(name:) if NAMES.include?(name)

      raise UsageError, "'#{name}' is not a platform Outfit builds rubies for. Platforms: #{NAMES.join(', ')}."
    end

    # The platform of the computer described by +gem_platform+ (default:
    # this one). Raises Outfit::Error when Outfit builds no ruby for it.
    #
    # RubyGems names a Mac with its Darwin version and a Linux computer
    # with its C library, when that is not glibc. A target needs neither:
    # one macOS ruby serves every supported version, and only glibc
    # Linux has rubies. RubyInstaller's Ruby names Windows exactly as
    # the target is named, +x64-mingw-ucrt+.
    #
    # [gem_platform] A Gem::Platform (default: Gem::Platform.local).
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Outfit::Platform.local(Gem::Platform.new("arm64-darwin-25")).name # => "arm64-darwin"
    #--
    # SPDX-SnippetEnd
    #++
    def self.local(gem_platform = Gem::Platform.local)
      name = target_name(gem_platform)
      return new(name:) if NAMES.include?(name)

      raise Error, "Outfit builds no ruby for this computer's platform (#{gem_platform}). " \
        "Build on one it has: #{NAMES.join(', ')}."
    end

    private_class_method def self.target_name(gem_platform) # :nodoc:
      cpu = gem_platform.cpu
      os = gem_platform.os
      version = gem_platform.version
      return "#{cpu}-darwin" if os == "darwin"
      return "#{cpu}-linux" if os == "linux" && [nil, "gnu"].include?(version)
      return "#{cpu}-linux-musl" if os == "linux" && version == "musl"

      gem_platform.to_s
    end

    # Whether the platform is Windows, whose apps are a .exe in a .zip.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Outfit::Platform.find("x64-mingw-ucrt").windows? # => true
    #--
    # SPDX-SnippetEnd
    #++
    def windows?
      name.end_with?("-mingw-ucrt")
    end

    # The operating system's name, as the libraries it provides are listed
    # under (Outfit::Linkage): +darwin+, +linux+, or +windows+.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Outfit::Platform.find("aarch64-linux").os # => "linux"
    #--
    # SPDX-SnippetEnd
    #++
    def os
      return "windows" if windows?

      name.end_with?("-darwin") ? "darwin" : "linux"
    end

    # The processor the platform's apps run on, as Outfit::Binary names
    # the processor a compiled file is for: +x86_64+ or +aarch64+, which
    # RubyGems calls +x64+ on Windows and +arm64+ on macOS.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Outfit::Platform.find("arm64-darwin").cpu # => "aarch64"
    #--
    # SPDX-SnippetEnd
    #++
    def cpu
      name.start_with?("x86_64-", "x64-") ? "x86_64" : "aarch64"
    end

    # The oldest macOS the platform's apps run on (MACOS_MINIMUM), or
    # +nil+ for a platform that is not macOS.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Outfit::Platform.find("arm64-darwin").macos_minimum # => "26.0"
    #--
    # SPDX-SnippetEnd
    #++
    def macos_minimum
      (os == "darwin") ? MACOS_MINIMUM : nil
    end

    # Whether the platform is Linux with musl's C library in place of
    # glibc's, as Alpine is.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Outfit::Platform.find("x86_64-linux-musl").musl? # => true
    #--
    # SPDX-SnippetEnd
    #++
    def musl?
      name.end_with?("-linux-musl")
    end

    # The oldest glibc the platform's apps run on (GLIBC_MINIMUM), or +nil+
    # for a platform that is not Linux with glibc.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Outfit::Platform.find("x86_64-linux").glibc_minimum # => "2.28"
    #--
    # SPDX-SnippetEnd
    #++
    def glibc_minimum
      (os == "linux" && !musl?) ? GLIBC_MINIMUM : nil
    end

    # The platform's name.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   "hello-#{Outfit::Platform.find('x86_64-linux')}" # => "hello-x86_64-linux"
    #--
    # SPDX-SnippetEnd
    #++
    def to_s
      name
    end
  end
end
