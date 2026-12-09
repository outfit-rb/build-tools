# frozen_string_literal: true

class PinWatch
  # The MSYS2 packages that build a Windows runtime (msys2.packages in
  # runtime/sources.yml), read from the package database of each
  # repository they come from (databases in runtime/upstreams.yml).
  #
  # MSYS2 is one rolling repository: it replaces a package with each new
  # build, and a package built against a newer library than the set holds
  # may no longer link with the rest. So the set moves as one: every
  # package to the build the databases name at one reading, and only when
  # each package of a MINGW environment then finds every package it
  # depends on in the set, by name or by what one provides. The MSYS
  # packages among them (make, Perl) depend on MSYS2's base system, which
  # msys2.base pins apart, so theirs are not looked for in the set.
  #
  #   set = PinWatch::Msys2Set.new(databases: {"mingw/ucrt64" => URL}, mirror: "https://repo.msys2.org")
  #   set.newest(pins) { |url| fetch.zstd(url) }
  #   # => {"x64-mingw-ucrt" => {"mingw/ucrt64/...-1.4-2-any.pkg.tar.zst" => Package, ...}}
  class Msys2Set < Data.define(:databases, :mirror)
    # One package as its repository's database describes it, where its
    # file is the repository's path to the package's file (path).
    class Package < Data.define(:repository, :name, :base, :filename, :version, :sha256, :depends, :provides)
      # Where the package's file is, below the mirror.
      def path = "#{repository}/#{filename}"
    end

    # The name of a package's file: the package's name, its version
    # (pkgver-pkgrel), and its architecture.
    FILE = /\A(?<name>.+)-(?<version>[^-]+-[^-]+)-[^-]+\.pkg\.tar\.\w+\z/

    # The set runtime/upstreams.yml's +entry+ names.
    def self.from(entry)
      new(databases: entry.fetch("databases"), mirror: entry.fetch("mirror"))
    end

    # The name and version of the package whose file is at +path+.
    def self.file(path)
      File.basename(path).match(FILE) or raise Error, "#{path} is no name of an MSYS2 package's file"
    end

    # +version+ without pacman's epoch or MSYS2's release, as the
    # package's upstream released it: 1.4 for 1.4-2, 3.0.11 for 1~3.0.11-2.
    def self.released(version) = version.sub(/-[^-]+\z/, "").sub(/\A\d+[~:]/, "")

    # The packages the databases name now in place of each that +pins+
    # holds, by platform, then by the path the pin holds: the mapping of
    # msys2.packages, whose version is not a platform. +read+ answers a
    # database's URL with the tar it unpacks to.
    def newest(pins, &read)
      index = databases.to_h { |repository, url| [repository, packages(repository, read.call(url), url)] }
      pins.except("version").to_h do |platform, files|
        set = files.keys.to_h { |path| [path, find(index, path)] }
        missing = unmet(set.values)
        raise Error, "MSYS2's #{platform} set would lack what its packages depend on: #{missing.join(', ')}" unless missing.empty?

        [platform, set]
      end
    end

    # The day +today+, as the set's new version, when the databases name
    # another build of any package of +pins+; nil when they name each
    # build it holds.
    def newer(pins, today, &)
      moved = newest(pins, &).any? { |_, set| set.any? { |path, package| package.path != path } }
      moved ? today.iso8601 : nil
    end

    private def find(index, path)
      repository = File.dirname(path)
      name = Msys2Set.file(path)[:name]
      index.fetch(repository) { raise Error, "runtime/upstreams.yml names no database of MSYS2's #{repository}" }
        .fetch(name) { raise Error, "MSYS2's #{repository} database no longer has #{name}" }
    end

    # What a MINGW package of +set+ depends on that no package of the set
    # is or provides.
    private def unmet(set)
      held = set.flat_map { |package| [package.name, *package.provides] }.map { |name| bare(name) }
      set.reject { |package| package.repository.start_with?("msys/") }.flat_map do |package|
        package.depends.reject { |depend| held.include?(bare(depend)) }.map { |depend| "#{package.name} needs #{depend}" }
      end
    end

    private def bare(depend) = depend[/\A[^<>=]+/]

    # Every package +tar+, the database of +repository+ read from +url+,
    # describes, by name. A database is a tar of one folder for each
    # package, whose desc file lists its fields as %NAME% and its values.
    private def packages(repository, tar, url)
      found = {}
      Gem::Package::TarReader.new(StringIO.new(tar)).each do |entry|
        next unless entry.full_name.end_with?("/desc")

        package = package(repository, entry.read)
        found[package.name] = package
      end
      raise Error, "#{url} describes no package" if found.empty?

      found
    rescue Gem::Package::Error => e
      raise Error, "#{url} is no MSYS2 database: #{e.message}"
    end

    private def package(repository, desc)
      fields = desc.split(/\n{2,}/).to_h { |block| block.lines(chomp: true).then { |key, *values| [key.to_s.delete("%"), values] } }
      one = -> (key) { fields.fetch(key, []).first or raise Error, "an MSYS2 package's desc has no %#{key}%" }
      Package.new(repository:, name: one.call("NAME"), base: fields.fetch("BASE", []).first, filename: one.call("FILENAME"),
        version: one.call("VERSION"), sha256: one.call("SHA256SUM"), depends: fields.fetch("DEPENDS", []),
        provides: fields.fetch("PROVIDES", []))
    end
  end
end
