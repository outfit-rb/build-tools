# frozen_string_literal: true

require "digest"
require "rubygems/package"
require "stringio"
require "yaml"
require "zlib"
require_relative "../../tasks/download_cache"

# Ruby's source for a test's ruby: a gzip tarball shaped as a release's,
# whose LEGAL is the test's, kept in a download cache of the test's own,
# and inputs/sources.yml's pins with Ruby's pin naming that tarball by
# its SHA-256, and each other archive the license audit reads
# (LicenseAudit::Code) one of files that say
# nothing. Whatever reads the LEGAL of a ruby's
# source, or audits the ruby, through those pins and that cache finds them
# there and downloads nothing.
module RubySourceTarball
  # A LEGAL with a non-ASCII byte, as Ruby's has, that lists each path the
  # license map names (inputs/licenses.yml, ruby's legal) and no other but
  # those the map says it doesn't list, as the LEGAL of the Ruby the map
  # describes does.
  LEGAL = YAML.safe_load_file(File.expand_path("../../inputs/licenses.yml", __dir__)).fetch("components")
    .flat_map { |entry| entry.fetch("legal", []).reject { |part| part["unlisted"] }.flat_map { |part| part.fetch("paths") } }.uniq
    .then { |paths| "= LEGAL NOTICE INFORMATION\n\n#{paths.map { |path| "[#{path}]\n" }.join}\n  Copyright (c) Señor Example.\n" }

  # The URL the pins give the tarball, which serves nothing.
  URL = "https://example.invalid/ruby.tar.gz"

  MAP = YAML.safe_load_file(File.expand_path("../../inputs/licenses.yml", __dir__))

  # The archives whose files the license map says are its components' code,
  # but Ruby's: the names of the map's tables of code that are for each pin.
  ARCHIVES = MAP.fetch("components").select { |entry| entry["pin"] }.group_by { |entry| entry.fetch("pin") }.except("ruby")
    .transform_values { |entries| entries.map { |entry| entry.fetch("code") }.uniq }

  # An empty file for each pattern of the map's tables of code +names+, at a
  # path that the pattern matches.
  def self.files(names)
    patterns = names.flat_map { |name| MAP.fetch("code").fetch(name).fetch("files", ["a"]) }
    patterns.to_h { |pattern| [pattern.gsub(/\{([^,}]*)[^}]*\}/, '\1').gsub(/\*+/, "a"), ""] }
  end

  # Writes into +folder+ a tarball of Ruby's source holding +files+, each
  # by its path under the tarball's top folder, the download cache
  # downloads/ that holds it, and sources.yml, inputs/sources.yml with
  # Ruby's pin naming it; returns the paths of sources.yml and of the
  # cache.
  def self.write(folder, files = { "LEGAL" => LEGAL })
    pins = YAML.safe_load_file(File.expand_path("../../inputs/sources.yml", __dir__))
    downloads = File.join(folder, "downloads")
    pins.fetch("ruby").merge!(pin(File.join(folder, "ruby.tar.gz"), "ruby-#{pins.dig('ruby', 'version')}", files, downloads))
    ARCHIVES.each { |path, names| pins.dig(*path.split("/")).merge!(pin(File.join(folder, "#{path.tr('/', '-')}.tar.gz"), "source", files(names), downloads)) }
    sources = File.join(folder, "sources.yml")
    File.write(sources, YAML.dump(pins))
    [sources, downloads]
  end

  # Writes the tarball +path+ of +files+ under the top folder +top+, keeps it
  # in the download cache +downloads+, and returns what a pin says of it.
  def self.pin(path, top, files, downloads)
    tar = StringIO.new
    Gem::Package::TarWriter.new(tar) do |writer|
      files.each { |name, text| writer.add_file_simple("#{top}/#{name}", 0o644, text.bytesize) { |file| file.write(text) } }
    end
    Zlib::GzipWriter.open(path) { |gz| gz.write(tar.string) }
    sha256 = Digest::SHA256.file(path).hexdigest
    DownloadCache.new(downloads).add(path, URL, sha256)
    { "url" => URL, "sha256" => sha256, "mirrors" => [] }
  end
end
