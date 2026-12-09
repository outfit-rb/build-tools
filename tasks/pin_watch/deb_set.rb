# frozen_string_literal: true

class PinWatch
  # The Debian packages a build installs from files, one set for each
  # platform (such as ubuntu-jammy-packages in runtime/sources.yml), read
  # from the Packages index of each suite and component of the archive
  # each platform's files come from (suites and components in
  # runtime/upstreams.yml).
  #
  # Ubuntu's archive serves one build of a package in each suite of a
  # release, and only the newest in -updates and -security, so a pin of a
  # package's version stops resolving there once Ubuntu publishes the next
  # build. The set pins each package's file by its path in the archive's
  # pool and its SHA-256 instead, which a source that keeps every build
  # still serves, and moves as one: every package to the build the
  # indexes name at one reading, the first suite listed that has the
  # package winning. Ubuntu publishes each security update in -updates
  # too: on 2026-12-09, jammy-security's indexes for amd64 named no build
  # newer than jammy-updates' build of the same package, but for some of
  # the kernel's packages, which -updates lists several builds of.
  #
  #   set = PinWatch::DebSet.new(suites: %w[jammy-updates jammy], components: %w[main])
  #   set.newest(pins) { |url| fetch.call(url) }
  #   # => {"x86_64-linux" => {"pool/main/m/make-dfsg/make_4.3-4.1build1_amd64.deb" => Package, ...}}
  class DebSet < Data.define(:suites, :components)
    # One package as an index describes it, where its file is the path to
    # it below the archive (filename).
    Package = Data.define(:name, :version, :filename, :sha256)

    # The architecture Debian names each platform's packages for.
    ARCHITECTURES = { "x86_64-linux" => "amd64", "aarch64-linux" => "arm64" }.freeze

    # The set runtime/upstreams.yml's +entry+ names.
    def self.from(entry)
      new(suites: entry.fetch("suites"), components: entry.fetch("components"))
    end

    # The name of the package whose file is at +path+, as Debian names a
    # package's file: NAME_VERSION_ARCHITECTURE.deb.
    def self.name(path) = File.basename(path).split("_").first

    # The packages the indexes name now in place of each that +pins+
    # holds, by platform, then by the path the pin holds. +read+ answers
    # an index's URL with its gzip-compressed body.
    def newest(pins, &read)
      pins.fetch("packages").to_h do |platform, files|
        served = served(pins.fetch("archives").fetch(platform), platform, read)
        [platform, files.keys.to_h { |path| [path, one(served, DebSet.name(path), platform)] }]
      end
    end

    # The day +today+, as the set's new version, when the indexes name
    # another build of any package of +pins+; nil when they name each
    # build it holds.
    def newer(pins, today, &)
      moved = newest(pins, &).any? { |_, set| set.any? { |path, package| package.filename != path } }
      moved ? today.iso8601 : nil
    end

    # The URL of each index of the archive at +archive+ for +platform+,
    # in the order its packages win.
    def indexes(archive, platform)
      architecture = ARCHITECTURES.fetch(platform) { raise Error, "Debian names no architecture for #{platform}" }
      suites.product(components).map { |suite, component| "#{archive}/dists/#{suite}/#{component}/binary-#{architecture}/Packages.gz" }
    end

    # The one build of the package +name+ that +served+ lists. A suite
    # can list several builds of one package (Ubuntu's -updates does, of
    # some of the kernel's), and the set names no newest without ordering
    # Debian's versions, so it stops there.
    private def one(served, name, platform)
      builds = served.fetch(name) { raise Error, "no suite of #{suites.join(', ')} has #{name} for #{platform}" }
      raise Error, "a suite lists #{builds.size} builds of #{name} for #{platform}: #{builds.map(&:version).join(', ')}" unless builds.one?

      builds.first
    end

    # The builds of every package the indexes of +archive+ for +platform+
    # describe, by name, each from the first index that has it.
    private def served(archive, platform, read)
      indexes(archive, platform).reverse.each_with_object({}) do |url, found|
        found.merge!(packages(read.call(url), url))
      end
    end

    # The builds of every package the gzip-compressed index +body+ from
    # +url+ describes, by name. An index is a paragraph of Field: value
    # lines for each build.
    private def packages(body, url)
      Zlib.gunzip(body).split(/\n{2,}/).filter_map { |paragraph| package(paragraph) }.group_by(&:name)
    rescue Zlib::Error => e
      raise Error, "#{url} is no gzip-compressed index: #{e.message}"
    end

    private def package(paragraph)
      fields = paragraph.scan(/^([\w-]+): ?(.*)$/).to_h
      return unless fields.key?("Package")

      Package.new(name: fields.fetch("Package"), version: fields.fetch("Version"), filename: fields.fetch("Filename"),
        sha256: fields.fetch("SHA256"))
    end
  end
end
