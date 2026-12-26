# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "securerandom"

class RubyBuilder
  # The Rubies that rubies' builds compiled from source, each kept as
  # an archive named for the digest of its inputs (BuiltRuby.key), so
  # that a later build whose Ruby has the same inputs unpacks it instead
  # of compiling it again. Compiling Ruby takes most of a ruby's build,
  # and a Ruby has far fewer inputs than its ruby: a change to the
  # launcher, the license records, or how a ruby is put together
  # leaves the Ruby's key as it was.
  #
  # The archives are in a folder beside the downloads
  # (DownloadCache.folder), which every build on the computer shares.
  # Builds running at once may each keep the same Ruby: each writes a
  # file under a random name, so that builds in containers whose process
  # numbers repeat do not share one, and renames it into place, so a
  # reader finds a whole archive or none. Each archive has its SHA-256
  # beside it, which a build checks before it unpacks the archive: a
  # Ruby whose archive a crash cut short, or a disk changed, is compiled
  # again, never unpacked.
  class BuiltRuby
    # The files a Ruby's build reads besides its pins: the build of
    # Ruby and of the libraries linked into it, the option of Ruby's
    # configure that mobile.rb holds, its pruning and checks,
    # the image glibc Linux builds it in, and this archive's own form. A
    # file that is not here and changes the Ruby would let a build unpack
    # a Ruby that is no longer what its inputs make, so a file in doubt
    # is here.
    INPUTS = {
      "Ruby's build" => %w[
        .github/scripts/glibc-ruby.sh
        tasks/download_cache.rb
        tasks/ruby_archive.rb
        tasks/ruby_builder.rb
        tasks/ruby_builder/built_ruby.rb
        tasks/ruby_builder/ca_bundle.rb
        tasks/ruby_builder/crypt.c
        tasks/ruby_builder/crypt.rb
        tasks/ruby_builder/gmp.rb
        tasks/ruby_builder/linux.rb
        tasks/ruby_builder/mobile.rb
        tasks/ruby_builder/patches.rb
        tasks/ruby_builder/pruning.rb
        tasks/ruby_builder/ruby_build.rb
        patches/lib/series.rb
        patches/*/series.yml
        patches/*/*.patch
        patches/openssl/*/series.yml
        patches/openssl/*/*.patch
        lib/outfit/binary.rb
        lib/outfit/binary/**/*.rb
        lib/outfit/download.rb
        lib/outfit/platform.rb
      ],
    }.freeze

    # The files the build of iOS's Ruby, and of visionOS's, reads. Packing the XCFramework
    # (ios.rb) is not among them, since it changes no byte of the Ruby;
    # IOSCrossBuild keeps for it what it reads of the build.
    IOS_INPUTS = {
      "Ruby's build" => %w[
        tasks/download_cache.rb
        tasks/ruby_builder.rb
        tasks/ruby_builder/built_ruby.rb
        tasks/ruby_builder/gmp.rb
        tasks/ruby_builder/ios_cross_build.rb
        tasks/ruby_builder/mobile.rb
        tasks/ruby_builder/recipe.rb
        tasks/ruby_builder/patches.rb
        patches/lib/series.rb
        patches/*/series.yml
        patches/*/*.patch
        patches/openssl/*/series.yml
        patches/openssl/*/*.patch
        lib/outfit/download.rb
      ],
    }.freeze

    # The pins of inputs/sources.yml a Ruby's build reads (RubyArchive):
    # Ruby's source, ruby-build's Rust, musl-ruby's libraries and CA
    # bundle, and the images and tools glibc Linux builds in; and an opt-in
    # ruby's Ruby reads OPT_IN_PINS too.
    PINS = %w[ruby ruby-build musl-ruby manylinux manylinux-ruby almalinux-perl almalinux-10-perl].freeze

    # The pins only an opt-in ruby's Ruby reads: libxcrypt, which glibc
    # Linux's links, and glibc, whose image aarch64-linux's is built in;
    # and GMP's, where the license map has the ruby hold it (Gmp.held?).
    OPT_IN_PINS = %w[libxcrypt glibc].freeze

    # The pins under mobile in inputs/sources.yml that iOS's Ruby and
    # visionOS's are built from, besides Ruby's source and an opt-in ruby's GMP: the
    # libraries it links.
    IOS_LIBRARIES = %w[openssl libyaml libffi].freeze

    # How many archives of each platform the folder keeps: those used
    # last, so that a computer that moves between a few commits keeps
    # each of their Rubies, and one that follows the daily pin of Ruby's
    # master does not fill its disk.
    KEPT = 4

    # How long a partial file, or a record whose archive is not there, may
    # sit in the folder before a build that keeps a Ruby of its platform
    # removes it, as a crashed build's: well past the time it takes to
    # write one.
    STALE = 60 * 60

    # The file in a kept archive that names the folder it was built in,
    # whose path the libraries' pkg-config and libtool files hold.
    BUILT_IN = ".built-in"

    # The folder the archives are kept in: <tt>$XDG_CACHE_HOME/outfit/rubies</tt>,
    # or <tt>~/.cache/outfit/rubies</tt>, read from +env+.
    def self.folder(env = ENV)
      File.join(File.dirname(DownloadCache.folder(env)), "rubies")
    end

    # The files the Ruby of +platform+'s ruby is built from, as globs
    # under the repository's root, by input.
    def self.inputs(platform)
      Mobile::APPLE.include?(platform.name) ? IOS_INPUTS : INPUTS
    end

    # The pins of +sources+ (inputs/sources.yml) the Ruby of +platform+'s
    # ruby is built from, or with +opt_in+ its opt-in ruby's: PINS, an
    # opt-in ruby's OPT_IN_PINS, and those of the code that the license map
    # has the ruby hold (Gmp.held?, Crypt.held?).
    def self.pins(sources, platform, opt_in: false)
      gmp = opt_in && Gmp.held?(platform.name, opt_in:)
      return { **sources.slice("ruby", *(Gmp::PIN if gmp)), **sources.fetch("mobile").slice(*IOS_LIBRARIES) } if Mobile::APPLE.include?(platform.name)

      crypt = Crypt.held?(platform.name, opt_in:)
      [*PINS, *(OPT_IN_PINS if opt_in), *(Gmp::PIN if gmp), *(Crypt::PIN if crypt)].to_h { |name| [name, sources[name]] }
    end

    # +builder+ is the RubyBuilder whose Ruby this is; +folder+ is where
    # the archives are kept.
    def initialize(builder, folder: BuiltRuby.folder)
      @builder = builder
      @folder = folder
    end

    # The path of the archive of the Ruby built from the inputs +key+
    # (a Key) names.
    def path(key)
      File.join(@folder, "ruby-#{@builder.platform.name}-#{key.digest}.tar.gz")
    end

    # The path of the file beside the archive of +key+ that holds the
    # archive's SHA-256.
    def checksum_path(key)
      "#{path(key)}.sha256"
    end

    # Unpacks the Ruby +key+ names into the build folder of +archive+ (a
    # RubyArchive, or Mobile::Rubies), as its build would have left it
    # (its #outputs), and returns true; or
    # returns false, and changes nothing, when no Ruby of that key is
    # kept. A kept Ruby that is not whole, whether its record of the
    # archive's SHA-256 is missing or another, or it does not unpack,
    # is removed and not unpacked, and the build compiles Ruby as it
    # would have without it.
    def unpack(key, archive)
      kept = path(key)
      return false unless File.file?(kept)

      problem = flaw(key)
      problem ||= unpack_into(kept, archive)
      return reuse(kept) unless problem

      warn "#{@builder.platform}: #{kept} #{problem}, so it is removed and Ruby is compiled"
      FileUtils.rm_rf(archive.build_dir)
      FileUtils.rm_f([kept, checksum_path(key)])
      false
    end

    # Keeps what +archive+'s #ruby left in its build folder as the Ruby
    # +key+ names, and returns the archive's path.
    def keep(key, archive)
      kept = path(key)
      FileUtils.mkdir_p(@folder)
      forget_stale
      File.write(File.join(archive.build_dir, BUILT_IN), archive.build_dir)
      partial = "#{kept}.#{SecureRandom.hex(8)}.part"
      begin
        @builder.run("tar", "-czf", File.basename(partial), "-C", archive.build_dir, BUILT_IN, *archive.outputs, chdir: @folder)
        # The record first: a build that finds the archive finds its
        # record, and one that finds a record alone finds no archive.
        write_checksum(key, Digest::SHA256.file(partial).hexdigest)
        File.rename(partial, kept)
      ensure
        FileUtils.rm_f(partial)
      end
      puts "#{@builder.platform}: kept the Ruby it built in #{kept}"
      forget_old
      kept
    end

    # What is wrong with the kept archive of +key+ before it is
    # unpacked, as a clause that follows its path, or nil.
    private def flaw(key)
      record = checksum_path(key)
      return "has no record of its SHA-256" unless File.file?(record)

      "does not match its recorded SHA-256" unless File.read(record).strip == Digest::SHA256.file(path(key)).hexdigest
    rescue SystemCallError => e
      "cannot be read (#{e.message})"
    end

    # Unpacks the archive +kept+ and returns nil, or returns what went
    # wrong as a clause that follows its path.
    private def unpack_into(kept, archive)
      FileUtils.rm_rf(archive.build_dir)
      FileUtils.mkdir_p(archive.build_dir)
      # The build owns what it unpacks: as root of a user namespace (the
      # glibc rubies' image, entered with bubblewrap), tar otherwise
      # keeps the archive's owners, which the namespace cannot map
      # (RubyBuild#unpack). The archive is named by its file name, from
      # its own folder: GNU tar reads "C:" in the path of C:/x.tar.gz as a
      # remote host.
      @builder.run("tar", "-xzf", File.basename(kept), "-C", archive.build_dir, "--no-same-owner", chdir: File.dirname(kept))
      relocate(archive.build_dir)
      nil
    rescue RuntimeError, SystemCallError => e
      "does not unpack (#{e.message})"
    end

    private def reuse(kept)
      puts "#{@builder.platform}: reused the Ruby built from the same inputs, #{kept}"
      FileUtils.touch(kept, nocreate: true)
      true
    end

    private def write_checksum(key, sum)
      partial = "#{checksum_path(key)}.#{SecureRandom.hex(8)}.part"
      File.write(partial, "#{sum}\n")
      File.rename(partial, checksum_path(key))
    end

    # Rewrites the folder a kept Ruby was built in to +build_dir+, where it
    # is now, in the libraries' pkg-config and libtool files, which name
    # it. Ruby's own files name no folder of the build (RubyArchive#relocate).
    private def relocate(build_dir)
      built_in = File.read(File.join(build_dir, BUILT_IN))
      return if built_in == build_dir

      Dir.glob(File.join(build_dir, "**", "*.{pc,la}")).each do |file|
        next if File.symlink?(file)

        text = File.read(file)
        File.write(file, text.gsub(built_in, build_dir)) if text.include?(built_in)
      end
    end

    private def forget_old
      name = /\Aruby-#{Regexp.escape(@builder.platform.name)}-\h{64}\.tar\.gz\z/
      kept = Dir.children(@folder).grep(name).map { |file| File.join(@folder, file) }.sort_by { |file| -File.mtime(file).to_f }
      kept.drop(KEPT).each { |file| FileUtils.rm_f([file, "#{file}.sha256"]) }
    end

    # Removes the partial files of this platform's archives and records,
    # and the records of its archives that are not there, that no build
    # has written to for STALE seconds. A build writes a record before it
    # renames its archive into place, so a younger one is a build at work.
    private def forget_stale
      platform = Regexp.escape(@builder.platform.name)
      partial = /\Aruby-#{platform}-\h{64}\.tar\.gz(?:\.sha256)?\.\h+\.part\z/
      record = /\Aruby-#{platform}-\h{64}\.tar\.gz\.sha256\z/
      stale = Dir.children(@folder).select { |file| file.match?(partial) || orphan?(file, record) }
        .map { |file| File.join(@folder, file) }
        .select { |file| File.mtime(file) < Time.now - STALE }
      FileUtils.rm_f(stale)
    end

    # Whether +file+ is a record, by the pattern +record+, of an archive
    # that is not in the folder.
    private def orphan?(file, record)
      file.match?(record) && !File.file?(File.join(@folder, file.delete_suffix(".sha256")))
    end
  end
end
