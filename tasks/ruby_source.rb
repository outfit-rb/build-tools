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

  # The tarball at +path+, whose files the license audit looks up by the
  # paths Ruby's LEGAL lists.
  class Tarball
    attr_reader :path

    def initialize(path)
      @path = path
    end

    # The files the tarball holds, by their paths under the top folder.
    def names
      @names ||= Zlib::GzipReader.open(path) do |gz|
        Gem::Package::TarReader.new(gz).each.select(&:file?).map { |entry| entry.full_name.sub(%r{\A[^/]+/}, "") }
      end
    end

    # The files of the tarball that +listed+, a path as Ruby's LEGAL lists
    # it, names: that file, each file under that folder, or each file its
    # glob matches. LEGAL writes an @ as \@, as RDoc reads it.
    def listed(listed)
      path = listed.gsub("\\@", "@")
      names.select { |name| name == path || name.start_with?("#{path}/") || (path.include?("*") && File.fnmatch(path, name)) }
    end
  end
end
