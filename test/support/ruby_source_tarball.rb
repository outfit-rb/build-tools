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
# its SHA-256. Whatever reads the LEGAL of a ruby's source through those
# pins and that cache finds it there and downloads nothing.
module RubySourceTarball
  # A LEGAL with a non-ASCII byte, as Ruby's has, that lists each path the
  # license map names (inputs/licenses.yml, ruby's legal) and no other,
  # as the LEGAL of the Ruby the map describes does.
  LEGAL = YAML.safe_load_file(File.expand_path("../../inputs/licenses.yml", __dir__)).fetch("components")
    .flat_map { |entry| entry.fetch("legal", []).flat_map { |part| part.fetch("paths") } }.uniq
    .then { |paths| "= LEGAL NOTICE INFORMATION\n\n#{paths.map { |path| "[#{path}]\n" }.join}\n  Copyright (c) Señor Example.\n" }

  # The URL the pins give the tarball, which serves nothing.
  URL = "https://example.invalid/ruby.tar.gz"

  # Writes into +folder+ a tarball of Ruby's source holding +files+, each
  # by its path under the tarball's top folder, the download cache
  # downloads/ that holds it, and sources.yml, inputs/sources.yml with
  # Ruby's pin naming it; returns the paths of sources.yml and of the
  # cache.
  def self.write(folder, files = { "LEGAL" => LEGAL })
    pins = YAML.safe_load_file(File.expand_path("../../inputs/sources.yml", __dir__))
    tarball = File.join(folder, "ruby.tar.gz")
    tar = StringIO.new
    Gem::Package::TarWriter.new(tar) do |writer|
      files.each { |name, text| writer.add_file_simple("ruby-#{pins.dig('ruby', 'version')}/#{name}", 0o644, text.bytesize) { |file| file.write(text) } }
    end
    Zlib::GzipWriter.open(tarball) { |gz| gz.write(tar.string) }
    sha256 = Digest::SHA256.file(tarball).hexdigest
    downloads = File.join(folder, "downloads")
    DownloadCache.new(downloads).add(tarball, URL, sha256)
    sources = File.join(folder, "sources.yml")
    File.write(sources, YAML.dump(pins.merge("ruby" => pins.fetch("ruby").merge("url" => URL, "sha256" => sha256))))
    [sources, downloads]
  end
end
