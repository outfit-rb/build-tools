# frozen_string_literal: true

require "rubygems/package"
require "zlib"
require_relative "comments"

class LicenseAudit
  # The archives of source that inputs/sources.yml pins, each a gzip
  # tarball with one top folder, and the comments of their files that speak
  # of copyright or terms. A pin is named by the path of its keys, such as
  # musl-ruby/openssl.
  class Archives
    # +sources+ is the pins, parsed, and +fetch+ gives the path of a pin's
    # archive.
    def initialize(sources, fetch)
      @sources = sources
      @fetch = fetch
      @comments = {}
    end

    # The version of the pin +name+: its own, or that of the pins it is one
    # of, as Rust's archives have.
    def version(name)
      pin(name).fetch("version").to_s
    end

    # Each file of the archive +name+ that has such comments, by its path
    # under the top folder, with them (Comments).
    def comments(name)
      @comments[name] ||= Zlib::GzipReader.open(@fetch.call(pin(name))) do |gz|
        Gem::Package::TarReader.new(gz).each.filter_map do |entry|
          next unless entry.file?

          path = entry.full_name.sub(%r{\A[^/]+/}, "")
          found = Comments.in(path, entry.read.to_s)
          [path, found] unless found.empty?
        end
      end
    end

    private def pin(name)
      name.split("/").reduce(@sources) { |pins, key| pins.slice("version").merge(pins.fetch(key)) }
    end
  end
end
