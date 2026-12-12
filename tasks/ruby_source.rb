# frozen_string_literal: true

require "rubygems/package"
require "zlib"

# Ruby's source as one gzip tarball shaped as a release's: a single top
# folder, such as ruby-VERSION/ for a release or ruby-source/ for one
# made from a commit of Ruby's master, that holds the files of Ruby's
# repository.
module RubySource
  # The tarball lacks a file Ruby's source holds.
  class Error < StandardError; end

  # The bytes of each of +names+, paths under the top folder, that the
  # tarball +path+ holds, by name. A name the tarball lacks is missing
  # from the result. Reading stops once every name is found.
  def self.read(path, names)
    Zlib::GzipReader.open(path) do |gz|
      found = {}
      Gem::Package::TarReader.new(gz).each do |entry|
        name = entry.full_name.sub(%r{\A[^/]+/}, "")
        found[name] = entry.read if names.include?(name)
        break if found.size == names.size
      end
      found
    end
  end

  # The text of Ruby's LEGAL in the tarball +path+: the code in Ruby's
  # source that isn't Ruby's own, and the terms of each. Raises Error
  # when the tarball holds none.
  def self.legal(path)
    read(path, ["LEGAL"]).fetch("LEGAL") { raise Error, "#{path} holds no LEGAL" }.force_encoding(Encoding::UTF_8)
  end
end
