# frozen_string_literal: true

require "digest"
require "fileutils"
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
  # the Fledge version that built it (ADR 109). You should not need to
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
  # rather than quietly taking it from GitHub.
  #
  # Wherever it comes from, a runtime must have the SHA-256 that the
  # +SHA256SUMS+ of this version's release lists for it. The release
  # publishes the runtimes a CI run tested for its commit, or for the
  # commit before it when its own only writes the version it releases,
  # and its +SHA256SUMS+ is the checksum of each, so a runtime that
  # matches is one that run tested. This class reads that file from GitHub, never
  # from a mirror, the first time it needs it, and keeps it in the cache
  # beside the runtimes, so that a later build with the runtime cached
  # needs no network. Only in +FLEDGE_RUNTIME_DIR+ may a runtime go
  # unchecked, while +FLEDGE_RUNTIME_DIR_UNCHECKED+ is set, as it is for
  # runtimes Fledge's own CI and contributors build from a checkout, whose
  # version may have no release; the log says so.
  #
  # A finder made with +copyleft+ finds each platform's copyleft runtime
  # (ADR 108), published beside the default one under a name of its own,
  # and never the default runtime in its place, whose Ruby may differ.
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

    # The file of a release that lists the SHA-256 of each of its other
    # files, as +sha256sum+ writes it.
    SUMS = "SHA256SUMS"

    # A line of SUMS: a SHA-256, and a file's name after two spaces, or a
    # space and an asterisk.
    SUM = /\A(?<sha256>\h{64}) [ *](?<name>.+)\z/

    # The file name of the runtime archive for +platform+ at +version+
    # (default: this Fledge's version): the platform's copyleft runtime
    # with +copyleft+, and its default runtime without.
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
    #   Fledge::Runtimes.file_name(Fledge::Platform.find("x86_64-linux"), version: "0.1.0", copyleft: true)
    #   # => "fledge-runtime-0.1.0-x86_64-linux-copyleft.tar.gz"
    #--
    # SPDX-SnippetEnd
    #++
    def self.file_name(platform, version: VERSION, copyleft: false)
      "fledge-runtime-#{version}-#{platform}#{'-copyleft' if copyleft}#{EXTENSION}"
    end

    # Creates the finder.
    #
    # [env] The environment to read +FLEDGE_RUNTIME_DIR+,
    #       +FLEDGE_RUNTIME_DIR_UNCHECKED+, +FLEDGE_RUNTIME_MIRROR+,
    #       +XDG_CACHE_HOME+, and +HOME+ from (default: +ENV+).
    # [releases] Where Fledge's releases keep their assets, which the
    #            release's SUMS always downloads from, and a runtime when
    #            no mirror is set (default: RELEASES).
    # [log] Where to say that a download is starting or trying again, or
    #       +nil+.
    # [sums] The path of a SUMS file to check runtimes against in place of
    #        the release's, or +nil+ for the release's (the default).
    # [waits] The seconds to wait before each try again of a download
    #         that failed for a moment (default: Download::WAITS).
    # [copyleft] Whether to find each platform's copyleft runtime in place
    #            of its default one (default: +false+).
    def initialize(env: ENV, releases: RELEASES, log: nil, sums: nil, waits: Download::WAITS, copyleft: false)
      @env = env
      @copyleft = copyleft
      @releases = releases
      @log = log
      @sums = sums
      @waits = waits
      @checked = {} # : Hash[String, String]
    end

    # A finder like this one, that finds each platform's copyleft runtime
    # with +copyleft+, and its default one without: for an app whose
    # runtime is known only once it is read, as Fledge::BuiltApp reads
    # one.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Runtimes.new.with(copyleft: true).at_hand(Fledge::Platform.find("x86_64-linux"))
    #   # => "/home/you/.cache/fledge/runtimes/fledge-runtime-0.1.0-x86_64-linux-copyleft.tar.gz"
    #--
    # SPDX-SnippetEnd
    #++
    def with(copyleft:)
      self.class.new(env: @env, releases: @releases, log: @log, sums: @sums, waits: @waits, copyleft:)
    end

    # The path of the runtime archive for +platform+, downloading it
    # into the cache first if it is not there. Raises Fledge::Error when
    # it cannot be found, downloaded, or checked.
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
      name = file_name(platform)
      directory = @env["FLEDGE_RUNTIME_DIR"].to_s
      unless directory.empty?
        return in_directory(directory, name) { released } || raise(Error, "FLEDGE_RUNTIME_DIR is #{directory}, which has no #{name}")
      end

      sha256 = listed(name, platform)
      cached = File.join(cache, name)
      return cached if File.file?(cached) && cached_matches?(cached, sha256)

      download(name, cached, sha256)
    end

    # The path of the runtime archive for +platform+ when this computer
    # has it, and can check it, in FLEDGE_RUNTIME_DIR or the cache, or
    # +nil+. Downloads nothing, not even the release's SUMS:
    # <tt>fledge build --from</tt> needs nothing but the app it builds
    # from, and takes from a runtime at hand only what no app holds yet.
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
      name = file_name(platform)
      directory = @env["FLEDGE_RUNTIME_DIR"].to_s
      return in_directory(directory, name) { kept_sums } unless directory.empty?

      cached = File.join(cache, name)
      sha256 = kept_sums&.fetch(name, nil)
      cached if sha256 && File.file?(cached) && Digest::SHA256.file(cached).hexdigest == sha256
    end

    # The folder downloaded runtimes are kept in, with the SUMS of each
    # release they came from in a folder named for its tag.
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

    # The name of the runtime archive this finder takes for +platform+.
    private def file_name(platform)
      self.class.file_name(platform, copyleft: @copyleft)
    end

    # The runtime +name+ in FLEDGE_RUNTIME_DIR, checked once for each
    # finder against the release's SUMS, which the block answers, or +nil+
    # when the folder has no such file.
    private def in_directory(directory, name, &sums)
      path = File.join(File.expand_path(directory), name)
      return nil unless File.file?(path)

      @checked[path] ||= checked(directory, name, path, sums)
    end

    # +path+, when FLEDGE_RUNTIME_DIR_UNCHECKED is set, as the log then
    # says, or when it matches what the release lists for +name+. Any
    # other runtime fails the build.
    private def checked(directory, name, path, sums)
      if unchecked?
        @log&.puts "#{name} in FLEDGE_RUNTIME_DIR (#{directory}) is used unchecked, since FLEDGE_RUNTIME_DIR_UNCHECKED is set"
        return path
      end
      sums = sums.call
      unless sums
        raise Error, "FLEDGE_RUNTIME_DIR is #{directory}: #{name} can't be checked without the v#{VERSION} release's #{SUMS}, " \
          "which fledge build --from doesn't download. Build once without --from, or set FLEDGE_RUNTIME_DIR_UNCHECKED=1 " \
          "to use it unchecked."
      end
      actual = Digest::SHA256.file(path).hexdigest
      return path if actual == sums[name]

      raise Error, "FLEDGE_RUNTIME_DIR is #{directory}, whose #{name} has SHA-256 #{actual}, but the v#{VERSION} release's " \
        "#{SUMS} lists #{sums[name] || 'nothing'} for it. Copy it again from the v#{VERSION} release, or, if you built it " \
        "yourself (rake runtime), set FLEDGE_RUNTIME_DIR_UNCHECKED=1 to use it unchecked."
    end

    # Whether FLEDGE_RUNTIME_DIR_UNCHECKED is set to anything but empty,
    # 0, f, false, n, or no, as Bundler reads a switch it takes from the
    # environment (Bundler::Settings#to_bool, lib/bundler/settings.rb in
    # bundler 4.0.20).
    private def unchecked?
      !@env["FLEDGE_RUNTIME_DIR_UNCHECKED"].to_s.match?(/\A(false|f|no|n|0|)\z/i)
    end

    private def cached_matches?(cached, sha256)
      return true if Digest::SHA256.file(cached).hexdigest == sha256

      @log&.puts "#{cached} does not match the v#{VERSION} release's #{SUMS}; downloading it again"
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
      raise Error, "FLEDGE_RUNTIME_MIRROR is #{mirror}, whose #{name} has SHA-256 #{e.actual}, but the v#{VERSION} release's " \
        "#{SUMS} lists #{e.expected} for it. The mirror does not hold the file this Fledge released; nothing was saved."
    rescue Error => e
      raise Error, "FLEDGE_RUNTIME_MIRROR is #{mirror}: #{e.message}"
    end

    # Downloads +name+ from this version's release folder of +base+.
    private def from(base, name, destination, sha256)
      folder = "#{base}/v#{VERSION}"
      @log&.puts "Downloading #{name} from #{folder}"
      Download.save("#{folder}/#{name}", to: destination, sha256:, waits: @waits, log: @log, env: @env)
    end

    # The SHA-256 the release lists for +name+, the runtime of +platform+.
    private def listed(name, platform)
      released[name] or raise Error, "The v#{VERSION} release's #{SUMS} lists no #{name}, so Fledge #{VERSION} has no #{lacking(platform)}."
    end

    # What a release that lists none of this finder's runtimes for
    # +platform+ lacks.
    private def lacking(platform)
      return "runtime for #{platform} to download" unless @copyleft

      "copyleft runtime for #{platform} to download, and builds on no other runtime in its place"
    end

    # Each file of this version's release, to its SHA-256: from +sums+
    # when it was given, from the cache when a build before kept it, and
    # otherwise from the release on GitHub, which this then keeps.
    private def released
      @released ||= kept_sums || fetched_sums
    end

    # The SUMS this finder may read without the network, or +nil+.
    private def kept_sums
      path = @sums || kept
      parse(File.read(path), path) if File.file?(path)
    end

    # Where the cache keeps this version's release's SUMS.
    private def kept
      File.join(cache, "v#{VERSION}", SUMS)
    end

    private def fetched_sums
      folder = "#{@releases}/v#{VERSION}"
      @log&.puts "Downloading #{SUMS} from #{folder}"
      url = "#{folder}/#{SUMS}"
      text = begin
        Download.read(url, waits: @waits, log: @log, env: @env)
      rescue Download::Missing => e
        raise Error, "Fledge #{VERSION} has no release to take runtimes from: #{e.message}. Install Fledge from a release " \
          "tag, or set FLEDGE_RUNTIME_DIR to a folder of runtimes you built (rake runtime) and FLEDGE_RUNTIME_DIR_UNCHECKED=1."
      end
      parse(text, url).tap { keep(text) }
    end

    # Writes +text+ where the cache keeps the release's SUMS, whole or
    # not at all, since a build after this one trusts it.
    private def keep(text)
      FileUtils.mkdir_p(File.dirname(kept))
      partial = "#{kept}.#{Process.pid}.part"
      File.write(partial, text)
      File.rename(partial, kept)
    end

    # The SHA-256 of each file +text+ (read from +source+) lists.
    private def parse(text, source)
      sums = {} # : Hash[String, String]
      text.each_line(chomp: true).with_index(1) do |line, number|
        next if line.strip.empty?

        sum = SUM.match(line) or raise Error, "#{source} is not a #{SUMS} file: its line #{number} is not a SHA-256 and a file name."
        sums[sum[:name].to_s] = sum[:sha256].to_s.downcase
      end
      sums
    end
  end
end
