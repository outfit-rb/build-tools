# frozen_string_literal: true

require "digest"
require_relative "download"
require_relative "entry"
require_relative "error"
require_relative "archive"
require_relative "version"

module Fledge
  # Finds the runtime archive for each platform you build for.
  #
  # A runtime is a launcher and a relocatable Ruby, built once per
  # platform by Fledge's own CI and attached to the GitHub Release of
  # the Fledge version that built it (ADR 093). You should not need to
  # build a Ruby, or own the toolchain that builds one, to ship an app,
  # so <tt>fledge build</tt> does not build runtimes itself; it fetches
  # them. Fetching on every build
  # would be slow, and Fledge's own CI builds apps from runtimes that no
  # release holds yet.
  #
  # This class looks in three places, in order. When the environment
  # variable +FLEDGE_RUNTIME_DIR+ names a folder, the runtime comes from
  # there and nowhere else: a copy of the release, for a build with no
  # network, or runtimes CI or a contributor just built. Otherwise it looks in a
  # cache (<tt>$XDG_CACHE_HOME/fledge/runtimes</tt>, or
  # <tt>~/.cache/fledge/runtimes</tt>), and if the runtime is not there,
  # it downloads it from this version's GitHub Release into the cache.
  # When +FLEDGE_RUNTIME_MIRROR+ names a base URL, the download comes
  # from there instead, as <tt>MIRROR/vVERSION/NAME</tt>, the path the
  # release has under <tt>https://github.com/setdef/Fledge/releases/download</tt>,
  # and from nowhere else: a mirror that lacks a file fails the build
  # rather than sending it to a host its owner chose to avoid.
  #
  # Wherever it comes from, a runtime must have the
  # SHA-256 this gem pins for it in +PINS+, which <tt>rake runtime:pin</tt>
  # wrote from the very runtimes the release then published. The
  # release's own +SHA256SUMS+ catches a damaged download, but a release
  # whose assets and sums were both replaced would pass it; the pins were
  # fixed when this gem was, so it does not, and neither does a mirror
  # that serves other bytes. Only in +FLEDGE_RUNTIME_DIR+ may a runtime
  # go unchecked, and the log says so each time: one this gem pins
  # nothing for, and one that does not match while
  # +FLEDGE_RUNTIME_DIR_UNCHECKED+ is set, as it is for runtimes Fledge's
  # own CI and contributors build from a checkout.
  #
  # Use it to get the archive Fledge::Assembly copies an app into.
  #
  # === Examples
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   runtimes = Fledge::Runtimes.new
  #   runtimes.archive(Fledge::Platform.find("x86_64-linux"))
  #   # => "/home/you/.cache/fledge/runtimes/fledge-runtime-0.0.0-x86_64-linux.tar.gz"
  #
  #   runtimes = Fledge::Runtimes.new(env: { "FLEDGE_RUNTIME_DIR" => "tmp/runtime" })
  #   runtimes.archive(Fledge::Platform.find("arm64-darwin"))
  #   # => "/path/to/tmp/runtime/fledge-runtime-0.0.0-arm64-darwin.tar.gz"
  #--
  # SPDX-SnippetEnd
  #++
  class Runtimes
    # Where Fledge's GitHub Releases keep their assets.
    RELEASES = "https://github.com/setdef/Fledge/releases/download"

    # The extension of every runtime archive. Runtimes are .tar.gz on
    # every platform, Windows too, whatever a built app ships in: Fledge
    # reads them, not the person who runs the app.
    EXTENSION = Archive::TAR_GZ

    # The SHA-256 of every asset of this version's release, as
    # +sha256sum+ writes them, committed before the release was tagged.
    # The release's +SHA256SUMS+ is this file.
    PINS = File.join(File.dirname(__FILE__), "SHA256SUMS")

    # A runtime archive's name when it carries the Fledge version that
    # built it and the platform it is for.
    VERSIONED = /\Afledge-runtime-(?<version>\d+\.\d+\.\d+(?:\.pre\.\d+)?)-(?<platform>.+)#{Regexp.escape(EXTENSION)}\z/

    # The file name of the runtime archive for +platform+ at +version+
    # (default: this Fledge's version).
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.file_name(Fledge::Platform.find("x86_64-linux"), version: "0.1.0")
    #   # => "fledge-runtime-0.1.0-x86_64-linux.tar.gz"
    #--
    # SPDX-SnippetEnd
    #++
    def self.file_name(platform, version: VERSION)
      "fledge-runtime-#{version}-#{platform}#{EXTENSION}"
    end

    # The folder, in a base that serves the releases' assets, of the
    # release that holds the runtime +name+: the tag of the Fledge version
    # a versioned name carries. The one place a runtime's name says which
    # release holds it.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.release_folder("fledge-runtime-0.1.0-x86_64-linux.tar.gz") # => "v0.1.0"
    #--
    # SPDX-SnippetEnd
    #++
    def self.release_folder(name)
      "v#{name[VERSIONED, :version]}"
    end

    # Creates the finder.
    #
    # [env] The environment to read +FLEDGE_RUNTIME_DIR+,
    #       +FLEDGE_RUNTIME_MIRROR+, +XDG_CACHE_HOME+, and +HOME+ from
    #       (default: +ENV+).
    # [releases] Where Fledge's releases keep their assets, which a
    #            runtime downloads from, in the folder its name says, when
    #            no mirror is set (default: RELEASES).
    # [log] Where to say that a download is starting or trying again, or
    #       +nil+.
    # [pins] The file of SHA-256s to check runtimes against (default:
    #        PINS).
    # [waits] The seconds to wait before each try again of a download
    #         that failed for a moment (default: Download::WAITS).
    def initialize(env: ENV, releases: RELEASES, log: nil, pins: PINS, waits: Download::WAITS)
      @env = env
      @releases = releases
      @log = log
      @pins = pins
      @waits = waits
      @checked = {} # : Hash[String, String]
    end

    # The path of the runtime archive for +platform+, downloading it
    # into the cache first if it is not there. Raises Fledge::Error when
    # it cannot be found or downloaded.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.new.archive(Fledge::Platform.local)
    #--
    # SPDX-SnippetEnd
    #++
    def archive(platform)
      find(archive_name(platform))
    end

    # The file name of the runtime archive for +platform+: the one the
    # pins name for it, or, when they name none, the one this Fledge's
    # version builds (Runtimes.file_name).
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.new.archive_name(Fledge::Platform.find("x86_64-linux"))
    #   # => "fledge-runtime-0.1.0-x86_64-linux.tar.gz"
    #--
    # SPDX-SnippetEnd
    #++
    def archive_name(platform)
      pinned_names.find { |name| name[VERSIONED, :platform] == platform.to_s } || self.class.file_name(platform)
    end

    # The path of the runtime archive for +platform+ when this computer
    # has it, in FLEDGE_RUNTIME_DIR or, matching its pin, in the cache, or
    # +nil+. Downloads nothing: <tt>fledge build --from</tt> needs nothing
    # but the app it builds from, and takes from a runtime at hand only
    # what no app holds yet.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.new(env: {}).at_hand(Fledge::Platform.local) # => nil
    #--
    # SPDX-SnippetEnd
    #++
    def at_hand(platform)
      name = archive_name(platform)
      directory = @env["FLEDGE_RUNTIME_DIR"].to_s
      return in_directory(directory, name) unless directory.empty?

      cached = File.join(cache, name)
      cached if File.file?(cached) && Digest::SHA256.file(cached).hexdigest == pinned(name)
    end

    private def find(name)
      directory = @env["FLEDGE_RUNTIME_DIR"].to_s
      unless directory.empty?
        return in_directory(directory, name) || raise(Error, "FLEDGE_RUNTIME_DIR is #{directory}, which has no #{name}")
      end

      sha256 = pin(name)
      cached = File.join(cache, name)
      return cached if File.file?(cached) && pinned?(cached, sha256)

      download(name, cached, sha256)
    end

    # The folder downloaded runtimes are kept in.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.new(env: { "HOME" => "/home/you" }).cache
    #   # => "/home/you/.cache/fledge/runtimes"
    #--
    # SPDX-SnippetEnd
    #++
    def cache
      base = @env["XDG_CACHE_HOME"].to_s
      base = File.join(@env["HOME"] || Dir.home, ".cache") if base.empty?
      File.join(File.expand_path(base), "fledge", "runtimes")
    end

    # The runtime +name+ in FLEDGE_RUNTIME_DIR, checked against its pin
    # once for each finder, or +nil+ when the folder has no such file.
    private def in_directory(directory, name)
      path = File.join(File.expand_path(directory), name)
      return nil unless File.file?(path)

      @checked[path] ||= checked(directory, name, path)
    end

    # +path+, when it matches the pin for +name+. A runtime this Fledge
    # pins nothing for, or one that does not match while
    # FLEDGE_RUNTIME_DIR_UNCHECKED is set, is used, and the log says it
    # is unchecked; one that does not match otherwise fails the build.
    private def checked(directory, name, path)
      sha256 = pinned(name)
      where = "FLEDGE_RUNTIME_DIR (#{directory})"
      unless sha256
        @log&.puts "Fledge #{VERSION} pins no SHA-256 for #{name}, so the one in #{where} is used unchecked"
        return path
      end
      actual = Digest::SHA256.file(path).hexdigest
      return path if actual == sha256

      unless unchecked?
        raise Error, "FLEDGE_RUNTIME_DIR is #{directory}, whose #{name} has SHA-256 #{actual}, but Fledge #{VERSION} " \
          "pins #{sha256} for it. Copy it again from the v#{VERSION} release, or, if you built it yourself " \
          "(rake runtime), set FLEDGE_RUNTIME_DIR_UNCHECKED=1 to use it unchecked."
      end
      @log&.puts "#{name} in #{where} does not match the SHA-256 Fledge #{VERSION} pins for it; " \
        "FLEDGE_RUNTIME_DIR_UNCHECKED is set, so it is used unchecked"
      path
    end

    # Whether FLEDGE_RUNTIME_DIR_UNCHECKED is set to anything but empty,
    # 0, f, false, n, or no, as Bundler reads a switch it takes from the
    # environment (Bundler::Settings#to_bool, lib/bundler/settings.rb in
    # bundler 4.0.20).
    private def unchecked?
      !@env["FLEDGE_RUNTIME_DIR_UNCHECKED"].to_s.match?(/\A(false|f|no|n|0|)\z/i)
    end

    private def pinned?(cached, sha256)
      return true if Digest::SHA256.file(cached).hexdigest == sha256

      @log&.puts "#{cached} does not match the SHA-256 this Fledge pins for it; downloading it again"
      false
    end

    private def download(name, destination, sha256)
      mirror = @env["FLEDGE_RUNTIME_MIRROR"].to_s.sub(%r{/+\z}, "")
      return from_mirror(mirror, name, destination, sha256) unless mirror.empty?

      from(@releases, name, destination, sha256)
    end

    # Downloads +name+ from the mirror, where the release that holds it
    # keeps it under the mirror's base: MIRROR/vVERSION/NAME. A mirror
    # that fails is not passed over for the release.
    private def from_mirror(mirror, name, destination, sha256)
      from(mirror, name, destination, sha256)
    rescue Download::Mismatch => e
      raise Error, "FLEDGE_RUNTIME_MIRROR is #{mirror}, whose #{name} has SHA-256 #{e.actual}, but Fledge #{VERSION} " \
        "pins #{e.expected} for it. The mirror does not hold the file this Fledge released; nothing was saved."
    rescue Error => e
      raise Error, "FLEDGE_RUNTIME_MIRROR is #{mirror}: #{e.message}"
    end

    # Downloads +name+ from the folder of +base+ that its release has.
    private def from(base, name, destination, sha256)
      folder = "#{base}/#{self.class.release_folder(name)}"
      @log&.puts "Downloading #{name} from #{folder}"
      Download.save("#{folder}/#{name}", to: destination, sha256:, waits: @waits, log: @log)
    end

    # The SHA-256 this Fledge pins for +name+, or +nil+.
    private def pinned(name)
      pins.each { |checksum, file| return checksum.downcase if file == name }
      nil
    end

    # The file names this Fledge pins a SHA-256 for.
    private def pinned_names
      pins.map(&:last)
    end

    # Each line of the pins as its SHA-256 and file name.
    private def pins
      return [] unless File.file?(@pins)

      File.readlines(@pins, chomp: true).map do |line|
        checksum, file = line.split(" ", 2)
        [checksum.to_s, file.to_s.strip.delete_prefix("*")]
      end
    end

    private def pin(name)
      pinned(name) or raise Error, "Fledge #{VERSION} pins no SHA-256 for #{name}, so it is not a released Fledge and has no " \
        "runtimes to download. Install Fledge from a release tag, or set FLEDGE_RUNTIME_DIR to a folder of " \
        "runtimes you built (rake runtime)."
    end
  end
end
