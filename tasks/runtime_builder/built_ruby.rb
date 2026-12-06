# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "fileutils"
require "json"

class RuntimeBuilder
  # The Rubies that runtimes' builds compiled from source, each kept as
  # an archive named for the digest of its inputs (BuiltRuby.key), so
  # that a later build whose Ruby has the same inputs unpacks it instead
  # of compiling it again. Compiling Ruby takes most of a runtime's build,
  # and a Ruby has far fewer inputs than its runtime: a change to the
  # launcher, the license records, or how a runtime is put together
  # leaves the Ruby's key as it was.
  #
  # The archives are in a folder beside the downloads
  # (DownloadCache.folder), which every build on the computer shares.
  # Builds running at once may each keep the same Ruby: each writes its
  # own file and renames it into place, so a reader finds a whole
  # archive or none.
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
        .github/scripts/glibc-runtime.sh
        tasks/download_cache.rb
        tasks/ruby_archive.rb
        tasks/runtime_builder.rb
        tasks/runtime_builder/built_ruby.rb
        tasks/runtime_builder/certificates.rb
        tasks/runtime_builder/linux.rb
        tasks/runtime_builder/mobile.rb
        tasks/runtime_builder/pruning.rb
        tasks/runtime_builder/ruby_build.rb
        tasks/runtime_builder/ruby_source.rb
        tasks/runtime_builder/system_certificates.rb
        lib/fledge/binary.rb
        lib/fledge/binary/**/*.rb
        lib/fledge/download.rb
        lib/fledge/platform.rb
      ],
    }.freeze

    # The pins of runtime/sources.yml a Ruby's build reads (RubyArchive):
    # ruby-build's Ruby and Rust, musl-ruby's libraries and CA bundle,
    # libxcrypt, and the image and tools glibc Linux builds in.
    PINS = %w[ruby-build musl-ruby libxcrypt manylinux manylinux-ruby almalinux-perl].freeze

    # How many archives of each platform the folder keeps: those used
    # last, so that a computer that moves between a few commits keeps
    # each of their Rubies, and one that follows the daily pin of Ruby's
    # master does not fill its disk.
    KEPT = 4

    # The file in a kept archive that names the folder it was built in,
    # whose path the libraries' pkg-config and libtool files hold.
    BUILT_IN = ".built-in"

    # The folder the archives are kept in: <tt>$XDG_CACHE_HOME/fledge/rubies</tt>,
    # or <tt>~/.cache/fledge/rubies</tt>, read from +env+.
    def self.folder(env = ENV)
      File.join(File.dirname(DownloadCache.folder(env)), "rubies")
    end

    # The pins of +sources+ (runtime/sources.yml) the Ruby of +platform+'s
    # runtime is built from. musl-ruby's own Ruby is left out: the build
    # takes ruby-build's.
    def self.pins(sources, platform)
      PINS.to_h { |name| [name, sources[name]] }
        .merge("musl-ruby" => sources.fetch("musl-ruby", {}).except("ruby"),
          "platform" => sources.dig("ruby", "platforms", platform.name))
    end

    # +builder+ is the RuntimeBuilder whose Ruby this is; +folder+ is where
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

    # Unpacks the Ruby +key+ names into the build folder of +archive+ (a
    # RubyArchive), as its #ruby would have left it, and returns true; or
    # returns false, and changes nothing, when no Ruby of that key is
    # kept.
    def unpack(key, archive)
      kept = path(key)
      return false unless File.file?(kept)

      puts "#{@builder.platform}: reusing the Ruby built from the same inputs, #{kept}"
      FileUtils.rm_rf(archive.build_dir)
      FileUtils.mkdir_p(archive.build_dir)
      @builder.run("tar", "-xzf", kept, "-C", archive.build_dir)
      relocate(archive.build_dir)
      FileUtils.touch(kept)
      true
    end

    # Keeps what +archive+'s #ruby left in its build folder as the Ruby
    # +key+ names, and returns the archive's path.
    def keep(key, archive)
      kept = path(key)
      FileUtils.mkdir_p(@folder)
      File.write(File.join(archive.build_dir, BUILT_IN), archive.build_dir)
      partial = "#{kept}.#{Process.pid}.part"
      @builder.run("tar", "-czf", partial, "-C", archive.build_dir, BUILT_IN, *archive.outputs)
      File.rename(partial, kept)
      puts "#{@builder.platform}: kept the Ruby it built in #{kept}"
      forget_old
      kept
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
      FileUtils.rm_f(kept.drop(KEPT))
    end
  end
end
