# frozen_string_literal: true

require "fileutils"
require_relative "armor"

class RubyBuilder
  # An MSYS2 of the build's own, which compiles Windows' Ruby: MSYS2's
  # base system and the packages of one of its environments (UCRT64 for
  # x64, CLANGARM64 for ARM64), unpacked into the build folder from the
  # files inputs/sources.yml pins (msys2), each checked against its
  # SHA-256 and its detached signature. Nothing of it ships: the
  # ruby holds only what its compilers built.
  #
  # Nothing of the computer's own MSYS2 takes part, and pacman never
  # runs, so no package comes from a repository's newest state: the
  # environment is exactly its pins, on a CI runner and on a
  # contributor's computer alike.
  class Msys2
    # The MSYS2 environment, as MSYSTEM names it, that builds each
    # Windows platform's Ruby, the folder its packages install into, and
    # its target triplet (MSYSTEM_CHOST).
    ENVIRONMENTS = {
      "x64-mingw-ucrt" => %w[UCRT64 ucrt64 x86_64-w64-mingw32],
      "aarch64-mingw-ucrt" => %w[CLANGARM64 clangarm64 aarch64-w64-mingw32],
    }.freeze

    # The variables of the computer's environment that would change what
    # the build compiles, links, or runs Ruby with: a compiler's, its
    # flags, pkg-config's folders, Ruby's own settings, and those of
    # another MSYS2 or RubyInstaller.
    BUILD_VARIABLES = %w[
      CC
      CXX
      CPP
      LD
      AR
      CFLAGS
      CXXFLAGS
      CPPFLAGS
      LDFLAGS
      LIBS
      PKG_CONFIG
      PKG_CONFIG_PATH
      PKG_CONFIG_LIBDIR
      PKG_CONFIG_SYSROOT_DIR
      RUBYOPT
      RUBYLIB
      GEM_HOME
      GEM_PATH
      BUNDLE_GEMFILE
      MSYS2_PATH
      MSYSTEM_PREFIX
      MINGW_PREFIX
      RI_DEVKIT
      RUBY_DLL_PATH
    ].freeze

    # Where MSYS2 publishes its packages and their signatures: a package
    # pin's path is relative to it. repo.msys2.org keeps every version;
    # mirror.msys2.org sends a download to a mirror near the computer,
    # which answered in a fifth of the time when tried, and may have
    # dropped an old version, so it is asked first and the repository
    # after it. Each file's SHA-256 and signature make either safe.
    REPOSITORY = "https://repo.msys2.org/"
    MIRROR = "https://mirror.msys2.org/"

    def initialize(builder:, build_dir:)
      @builder = builder
      @root = File.join(build_dir, "msys64")
      @pins = builder.sources.fetch("msys2")
      @msystem, @folder, @chost = ENVIRONMENTS.fetch(builder.platform.name)
      @added = []
    end

    attr_reader :root, :folder, :chost

    # Unpacks the base system and the environment's packages into the
    # build folder, after checking each file's signature, and returns
    # the MSYS2's root.
    def install
      FileUtils.rm_rf(@root)
      base = @pins.fetch("base")
      archive = verified(base, keyring: installer_keyring(base.fetch("signature").fetch("key")))
      unpack(archive, File.dirname(@root))
      raise "#{archive} holds no msys64/usr/bin/bash.exe" unless File.file?(bash)

      keyring = packager_keyring
      @pins.fetch("packages").fetch(@builder.platform.name).each do |path, pin|
        unpack(verified(package(path, pin), keyring:), @root)
      end
      @root
    end

    # Has every later #run find the programs of +folder+, after the
    # environment's own and Windows': a Rust compiler's folder, which holds
    # DLLs of GCC's names, such as libwinpthread-1.dll, that GCC's cc1.exe
    # would load in place of its own if the folder came first.
    def add_to_path(folder)
      @added << folder
    end

    # Runs +command+ in the environment, from the folder +chdir+, as
    # RubyBuilder#run runs one: through MSYS2's bash, with MSYSTEM set,
    # PATH holding only the environment's programs, MSYS2's own, and
    # Windows' System32, and the variables a compiler, pkg-config, or Ruby
    # reads (BUILD_VARIABLES) unset, so that configure scripts and make
    # find this MSYS2's tools and none the computer names. MSYSTEM_CHOST
    # and CONFIG_SITE are set as MSYS2's login shell sets them: a
    # configure script then takes its build triplet from this MSYS2's
    # config.site, and without them from config.guess, which names a
    # Windows build mingw64 where Ruby's architecture is mingw-ucrt. The rest of the
    # computer's variables reach the command, as every program's do. A
    # Hash before the command adds to the environment, and a PATH in it
    # goes before the environment's (GMP's folder, say).
    def run(*command, chdir:, out: $stdout, err: $stderr)
      env = command.first.is_a?(Hash) ? command.shift : {}
      env = environment.merge(env) { |name, ours, theirs| (name == "PATH") ? [theirs, ours].join(File::PATH_SEPARATOR) : theirs }
      @builder.run(env, bash, "-c", 'cd "$1" && shift && exec "$@"', "bash", path(chdir), *command,
        chdir:, out:, err:)
    end

    # The path MSYS2's programs give the Windows path +windows+: /c/x for
    # C:/x or C:\x.
    def path(windows)
      windows.tr("\\", "/").sub(%r{\A([A-Za-z]):(?=/|\z)}) { "/#{Regexp.last_match(1).downcase}" }
    end

    # The pin of the package at +path+ in MSYS2's repository, and of its
    # signature, as RubyBuilder#fetch_pin takes them.
    private def package(path, pin)
      {
        "url" => MIRROR + path,
        "mirrors" => [REPOSITORY + path],
        "sha256" => pin.fetch("sha256"),
        "signature" => { "url" => "#{MIRROR}#{path}.sig", "mirrors" => ["#{REPOSITORY}#{path}.sig"], "sha256" => pin.fetch("signature") },
      }
    end

    private def environment
      system32 = File.join(ENV.fetch("SystemRoot", "C:/Windows"), "System32")
      {
        **BUILD_VARIABLES.to_h { |name| [name, nil] },
        "MSYSTEM" => @msystem,
        "MSYSTEM_CHOST" => @chost,
        "CONFIG_SITE" => File.join(@root, "etc", "config.site"),
        "CHERE_INVOKING" => "1",
        "PATH" => [File.join(@root, @folder, "bin"), File.join(@root, "usr", "bin"), system32, *@added].join(File::PATH_SEPARATOR),
      }
    end

    private def bash
      File.join(@root, "usr", "bin", "bash.exe")
    end

    # The keys MSYS2 signs its packages with, from the pinned
    # msys2-keyring package, as pacman-key reads them.
    private def packager_keyring
      package = @builder.fetch_pin(@pins.fetch("keyring"))
      unpacked = File.join(File.dirname(@root), "msys2-keyring")
      FileUtils.rm_rf(unpacked)
      FileUtils.mkdir_p(unpacked)
      unpack(package, unpacked)
      armored = File.read(File.join(unpacked, "usr", "share", "pacman", "keyrings", "msys2.gpg"))
      keyring(armored, "msys2-packagers.gpg")
    end

    # The key MSYS2 signs its installers and base archives with, which
    # must be the one the pin names, by fingerprint.
    private def installer_keyring(key)
      keyring(File.read(@builder.fetch(key.fetch("url"), key.fetch("sha256"))), "msys2-installer.gpg")
    end

    # Writes the ASCII-armored key blocks of +armored+ as one binary
    # keyring named +name+, which gpgv reads, and returns its path.
    private def keyring(armored, name)
      blocks = armored.scan(/^-----BEGIN PGP PUBLIC KEY BLOCK-----.*?^-----END PGP PUBLIC KEY BLOCK-----/m)
      raise "#{name}: no public key block" if blocks.empty?

      path = File.join(File.dirname(@root), name)
      File.binwrite(path, blocks.map { |block| Armor.dearmor(block) }.join)
      path
    end

    # Downloads the file +pin+ names, and its signature, and checks the
    # signature with gpgv against +keyring+ alone, by the fingerprint the
    # pin's key names when it names one. Returns the file's path.
    private def verified(pin, keyring:)
      file = @builder.fetch_pin(pin)
      signature = @builder.fetch_pin(pin.fetch("signature"))
      gpgv = @builder.which("gpgv") or raise "checking MSYS2's signatures needs gpgv (GnuPG) on PATH"
      # gpgv, an MSYS2 program on Windows, reads a keyring named in Windows' form as a
      # name in its home folder; MSYS2's form is a path to it everywhere.
      status = @builder.capture(gpgv, "--keyring", path(keyring), "--status-fd", "1", signature, file)
      fingerprint = pin.fetch("signature").fetch("key", {}).fetch("fingerprint", "\\h{40}")
      raise "#{pin.fetch('url')} is not signed by #{fingerprint}" unless status.match?(/^\[GNUPG:\] VALIDSIG \h{40} .* #{fingerprint}\r?$/)

      file
    end

    # Unpacks the Zstandard-compressed tarball +archive+ into +into+,
    # leaving out the files pacman keeps about a package.
    private def unpack(archive, into)
      FileUtils.mkdir_p(into)
      @builder.extract_tar_zst(archive, into, "--exclude=.PKGINFO", "--exclude=.BUILDINFO", "--exclude=.MTREE", "--exclude=.INSTALL")
    end
  end
end
