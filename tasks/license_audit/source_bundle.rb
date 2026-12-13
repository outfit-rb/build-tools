# frozen_string_literal: true

# SPDX-FileComment: Adapted from tasks/license_audit/source_bundle.rb on Fledge's
#   spike/permissive branch (58edf27d27912d062ccfa5c4960533a220c9eb24).
require "fileutils"
require "shellwords"
require "tmpdir"
require_relative "../../lib/outfit/archive"
require_relative "../../lib/outfit/download"
require_relative "../download_cache"
require_relative "../ruby_source"

class LicenseAudit
  # The complete corresponding source of a platform's LGPL libraries, of
  # the program an LGPL library is linked into, of a component whose
  # license asks that its source be available, and of the code in Ruby's
  # source under a license that asks the ruby to carry its source, in the
  # ruby's own notices/sources/, which every
  # app copies, and as one .tar.gz that each release publishes beside
  # that platform's ruby. The ruby's NOTICES names both.
  #
  # For each component of inputs/licenses.yml that has a source pin and
  # ships on the platform, a folder holds the pinned source exactly as
  # downloaded (checked against its SHA-256), the license texts, and a
  # BUILD.txt that says how the ruby's copy was built from it and how
  # to replace that copy. The LGPL asks for the library's source, not
  # that of the software that takes the ruby. The source travels with the
  # ruby, so that whoever conveys the ruby conveys the source with it
  # (LGPL-2.1, section 6(a)) whatever becomes of the release's host.
  class SourceBundle
    # Where in a ruby the sources are.
    FOLDER = "notices/sources"

    # Where in a ruby the files of Ruby's source are whose code the ruby
    # holds under a license that asks it to carry that code's source
    # (Outfit::LicensePolicy::SOURCE_IN_RUBY), each under its path in
    # Ruby's source, so that a reader finds it as Ruby publishes it.
    RUBY = "#{FOLDER}/ruby"

    # A bundle that cannot be written.
    class Error < StandardError; end

    # The rest of the object code of a program of a ruby that LGPL code is
    # linked into, +objects+, by their paths where the build left them,
    # and what the build linked them with: +flags+ before them, and
    # +libraries+ after them, each a word as GCC takes it, from the ruby's
    # folder (RubyBuilder::Recipe#relink).
    Relink = Data.define(:objects, :flags, :libraries)

    # The folder of a ruby that holds the rest of the object code of the
    # file +path+ of the ruby, such as bin/ruby, beside the source of
    # +source+, the source pin of LGPL code linked into it, from which
    # whoever receives the ruby links the file again with a modified copy
    # of that code (LGPL-2.1, section 6(a)).
    def self.relink_folder(source, path)
      File.join(FOLDER, source, "relink", path)
    end

    # What a ruby carries names no release of Outfit's, so that every
    # release whose ruby is built from the same files publishes it
    # unchanged: the bundle takes none until #write names its file. With
    # +opt_in+, the bundle is the platform's opt-in ruby's, and named for
    # it. +origin+ is the Origin the ruby is built at, by default
    # LicenseAudit.origin.
    def initialize(platform:, map: MAP, sources: SOURCES, downloads: DownloadCache.folder, archive: false, opt_in: false, origin: nil)
      @platform = platform
      @origin = origin
      @archive = archive
      @opt_in = opt_in
      @map = YAML.safe_load_file(map)
      @sources = YAML.safe_load_file(sources)
      @downloads = downloads
    end

    # The components that ship on the platform with a source pin.
    def components
      entries.select { |entry| entry["source"] && entry.fetch("kind") != "source" }
    end

    # The parts of the components that ship on the platform
    # (LicenseAudit::Part), such as code Ruby's LEGAL lists, and the
    # bundled gems the map's gems give a license, as the .gem Ruby's
    # source bundles each as, under a license that asks the ruby to carry
    # their source, which RUBY holds. A gem the map lists for some
    # platforms is the rubies' of those platforms.
    def parts
      gems = @map.fetch("gems", {}).map { |name, gem| gem.merge("paths" => ["gems/#{name}-[0-9]*.gem"]) }
      [*entries.flat_map { |entry| entry.fetch("legal", []) }, *gems]
        .select { |part| Part.describes?(part, @platform, opt_in: @opt_in) && LicenseAudit.category(part.fetch("license", "NONE")) == :source_in_ruby }
        .map { |part| Part.from_map(part) }
    end

    # Whether the platform ships nothing whose source Outfit publishes.
    def empty?
      components.empty? && parts.empty?
    end

    # Writes each component's folder, and the files of Ruby's source that
    # #parts name, into the ruby folder +ruby+,
    # under FOLDER, and returns FOLDER's path there, or nil when the
    # platform ships nothing whose source Outfit publishes. +relink+ gives,
    # by its path in the ruby, the Relink of each program a component is
    # linked into, whose objects go in that component's folder
    # (SourceBundle.relink_folder), and whose link its BUILD.txt gives.
    def copy_into(ruby, relink: {})
      return nil if empty?

      folder = File.join(ruby, FOLDER)
      FileUtils.mkdir_p(folder)
      components.each { |entry| add_component(folder, entry, relink) }
      add_ruby(File.join(ruby, RUBY))
      folder
    end

    # Writes the bundle into +directory+, in the file a release publishes
    # it as for a ruby of Ruby +version+, and returns its path, or nil
    # when the platform ships nothing whose source Outfit publishes.
    # +version+ names the file, a release asset, and nothing in it. With
    # +ruby+, a ruby folder that #copy_into wrote into, the bundle holds
    # that ruby's folders, object code for relinking included; without,
    # it holds each component's folder made from the pins, and raises
    # Error for a component that is linked into a program, whose object
    # code no pin gives.
    def write(directory, version:, ruby: nil)
      return nil if empty?

      name = ReleaseName.assets(version, @platform, opt_in: @opt_in).fetch(:sources)
      top = "#{ReleaseName.folder(@platform, opt_in: @opt_in)}-sources"
      path = File.join(directory, name)
      FileUtils.mkdir_p(directory)
      Dir.mktmpdir("source-bundle") do |stage|
        folder = File.join(stage, top)
        FileUtils.mkdir_p(folder)
        File.write(File.join(folder, "README.txt"), readme)
        ruby ? copy_from(ruby, folder) : add_pinned(folder)
        Outfit::Archive.pack(folder, to: path)
      end
      path
    end

    # Copies into +folder+ the sources #copy_into wrote into the ruby
    # folder +ruby+.
    private def copy_from(ruby, folder)
      sources = [*components.map { |entry| entry.fetch("source") }, *(File.basename(RUBY) unless parts.empty?)]
      sources.each { |source| FileUtils.cp_r(File.join(ruby, FOLDER, source), folder) }
    end

    # Writes into +folder+ the sources the pins give.
    private def add_pinned(folder)
      components.each { |entry| add_component(folder, entry, {}) }
      add_ruby(File.join(folder, File.basename(RUBY)))
    end

    private def entries
      LicenseAudit.entries(@map, @platform, archive: @archive, opt_in: @opt_in)
    end

    # Writes into +folder+ each file of Ruby's source, from the tarball of
    # Ruby's pin, under a path of one of #parts, by its path there.
    private def add_ruby(folder)
      return if parts.empty?

      pin = @sources.fetch("ruby")
      source = RubySource::Tarball.new(fetch(pin.fetch("url"), pin.fetch("sha256"), mirrors: pin.fetch("mirrors", [])))
      RubySource.read(source.path, parts.flat_map(&:paths).flat_map { |path| source.listed(path) }).each do |name, bytes|
        path = File.expand_path(name, folder)
        raise Error, "Ruby's source holds #{name}, which leads out of #{RUBY}/" unless path.start_with?("#{File.expand_path(folder)}/")

        FileUtils.mkdir_p(File.dirname(path))
        File.binwrite(path, bytes)
      end
    end

    private def add_component(top, entry, relink)
      folder = File.join(top, entry.fetch("source"))
      pin = @sources.fetch(entry.fetch("source"))
      source = pin.fetch("source", pin)
      FileUtils.mkdir_p(folder)
      FileUtils.cp(fetch(source.fetch("url"), source.fetch("sha256")), folder)
      FileUtils.cp(Dir.glob(File.join(Notices::NOTICES, entry.fetch("notice"), "*")), folder)
      linked = linked(entry, relink)
      linked.each do |path, objects|
        FileUtils.mkdir_p(target = File.join(folder, "relink", path))
        FileUtils.cp(objects.objects, target)
      end
      File.write(File.join(folder, "BUILD.txt"), build_text(entry, pin, linked))
    end

    # The Relink of each program of +relink+ that +entry+ is linked into,
    # by its path.
    private def linked(entry, relink)
      relink.select { |path, _| Array(entry["embedded"]).any? { |embedded| embedded.fetch("files").any? { |pattern| File.fnmatch(pattern, path) } } }
    end

    private def fetch(url, sha256, mirrors: [])
      DownloadCache.new(@downloads).fetch(url, sha256, mirrors:)
    end

    private def readme
      <<~README
        The complete corresponding source code of what Outfit's
        #{@platform}#{' opt-in' if @opt_in} ruby ships under a license that asks for its source:
        its libraries under the GNU Lesser General Public License, any
        program it ships that such a library is linked into, any
        component under a license that asks that its source be available,
        and the files of Ruby's source whose license asks the ruby to carry
        their source, in #{File.basename(RUBY)}/, as Ruby's source holds them.
        Each folder holds one component's source exactly as its publisher
        released it, its license, and BUILD.txt, which says how the ruby's
        copy was built and how to replace it. The ruby carries the same
        folders in #{FOLDER}/.

        #{contents.join("\n")}

        Outfit: #{Origin::OUTFIT}
        Built at: #{origin.url}
      README
    end

    # A line for each folder of the bundle: what it holds the source of.
    private def contents
      ruby = "  #{File.basename(RUBY)}/  %s, of Ruby #{@sources.dig('ruby', 'version')} (%s)"
      components.map { |entry| "  #{entry.fetch('source')}/  #{entry.fetch('name')} #{entry.fetch('version')} (#{entry.fetch('license')})" } +
        parts.map { |part| format(ruby, part.name, part.license) }
    end

    # The folder and BUILD.txt are the source pin's.
    private def build_text(entry, pin, linked)
      case entry.fetch("source")
      when "libxcrypt" then libxcrypt_text(pin)
      when "glibc" then glibc_text(pin, linked)
      when "gmp" then gmp_text(pin)
      else raise "no build instructions for #{entry.fetch('source')}"
      end
    end

    # glibc is the C library of the computer that runs the ruby, so the
    # ruby holds only the start code GCC links into each program, which
    # glibc 2.28's aarch64 start code offers under the LGPL alone.
    private def glibc_text(pin, linked)
      relink = linked["bin/ruby"] or raise Error, "the source of glibc goes with the object code of bin/ruby, which the build gives"
      rpm = File.basename(pin.fetch("source").fetch("url"))
      objects = relink.objects.map { |object| File.join(SourceBundle.relink_folder("glibc", "bin/ruby"), File.basename(object)) }
      link = Shellwords.join(["gcc", *relink.flags, *objects, *relink.libraries, "-o", "bin/ruby"])
      cpu = Outfit::Platform.find(@platform).cpu
      <<~BUILD
        bin/ruby in Outfit's #{@platform}#{' opt-in' if @opt_in} ruby holds glibc's start code,
        sysdeps/#{cpu}/start.S of glibc 2.28, which the linker took from
        Scrt1.o of AlmaLinux 8.10's glibc-devel #{pin.fetch('version')}. AlmaLinux built
        that glibc from #{rpm} (SHA-256 #{pin.fetch('source').fetch('sha256')},
        from #{pin.fetch('source').fetch('url')}), in this folder: glibc
        2.28's source, AlmaLinux's patches to it, and glibc.spec, which says
        how to build it. The rest of glibc that bin/ruby runs is the
        computer's own, which bin/ruby loads when it starts.

        bin/ruby was linked by outfit-rb/build-tools' tasks/ruby_builder.rb,
        in the build at
        #{origin.url},
        in PyPA's manylinux_2_28 image for #{cpu} (AlmaLinux 8) with the GCC
        of its gcc-toolset, from the rest of its object code, in relink/bin/ruby/
        in this folder, and the ruby's lib/libruby.so, as this command, run in
        the ruby's folder, links it:

          #{link}

        To link bin/ruby with modified start code, build glibc from the
        source RPM, modified or not (rpmbuild --rebuild #{rpm}
        builds glibc-devel, which holds Scrt1.o), and run that command with
        -B FOLDER after gcc, FOLDER being the folder that holds your Scrt1.o,
        crti.o, and crtn.o.
      BUILD
    end

    private def gmp_text(pin)
      require_relative "../ruby_builder"
      RubyBuilder::Gmp.build_text(@platform, pin, origin: origin.url)
    end

    private def libxcrypt_text(pin)
      require_relative "../ruby_builder"
      tarball = File.basename(pin.fetch("url"))
      <<~BUILD
        lib/libcrypt.so.2 in Outfit's #{@platform} ruby is libxcrypt
        #{pin.fetch('version')}, built from #{tarball} (SHA-256 #{pin.fetch('sha256')},
        from #{pin.fetch('url')}) by
        outfit-rb/build-tools' tasks/ruby_builder.rb
        (RubyBuilder::Linux#build_libxcrypt), in the build at
        #{origin.url},
        in PyPA's manylinux_2_28 image (AlmaLinux 8) with the GCC of its
        gcc-toolset:

          tar -xJf #{tarball}
          cd #{File.basename(tarball, '.tar.xz')}
          ./configure --prefix=PREFIX #{RubyBuilder::Linux::LIBXCRYPT_CONFIGURE.join(' ')}
          make
          make install
          strip --strip-unneeded PREFIX/lib/libcrypt.so.2

        To replace it, build libxcrypt (modified or not) the same way and copy
        PREFIX/lib/libcrypt.so.2 over the ruby's lib/libcrypt.so.2. bin/ruby
        loads it from there by its RPATH, $ORIGIN/../lib, and lib/libruby.so by
        its RPATH, $ORIGIN; both need crypt_r at the symbol version XCRYPT_2.0,
        which every libxcrypt 4 provides.
      BUILD
    end

    private def origin
      @origin ||= LicenseAudit.origin
    end
  end
end
