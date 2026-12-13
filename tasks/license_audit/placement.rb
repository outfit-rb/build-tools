# frozen_string_literal: true

require "digest"

class LicenseAudit
  # Where the code of each path that Ruby's LEGAL lists anew
  # (LegalMap::Recognized) is in a ruby: the files of the ruby that are
  # copies of its files in Ruby's source, byte for byte, which are wholly
  # that code; and the rest of its files, which a ruby may hold compiled
  # into another file, or not at all, as no file of the ruby can tell.
  # A copy is the only certain sign, since Ruby's build installs some of
  # its source unchanged and compiles the rest, even some Ruby code, into
  # its library.
  class Placement
    # +recognized+ are the paths to place; +source+ is the RubySource::Tarball
    # of Ruby's source; +files+ the files of the ruby, whose bytes +bytes+
    # reads; +left_out+ the text of the ruby's LicenseAudit::LEFT_OUT, or nil.
    def initialize(recognized, source:, files:, bytes:, left_out: nil)
      @recognized = recognized
      @source = source
      @files = files
      @bytes = bytes
      @left_out = LicenseAudit.left_out(left_out.to_s)
    end

    # The path in Ruby's source of each file of the ruby that is a copy
    # of one of a recognized path's files, by its path in the ruby.
    def copies
      @copies ||= sources.values.reduce({}, :merge).each_with_object({}) do |(name, bytes), found|
        by_digest.fetch(Digest::SHA256.hexdigest(bytes), []).each { |path| found[path] = name }
      end
    end

    # The files of Ruby's source under +found+'s path that no file of the
    # ruby is a copy of, and its build didn't leave out (LicenseAudit::LEFT_OUT).
    def remainder(found)
      sources.fetch(found).keys - copies.values - @left_out.keys
    end

    # The legal part of the license map (LicenseAudit::Part) for +found+:
    # its license, for the files that are copies of its code, as patterns
    # that match each file's path and no other.
    def part(found)
      held = sources.fetch(found).keys
      paths = copies.select { |_path, name| held.include?(name) }.keys
      { "paths" => [found.path], "license" => found.license, "files" => paths.map { |path| path.gsub(/[\\*?\[\]{}]/) { |char| "\\#{char}" } } }
    end

    # The files of Ruby's source under each recognized path, with their
    # bytes, but empty files, which hold no code.
    private def sources
      @sources ||= @recognized.to_h do |found|
        names = @source.listed(found.path)
        [found, RubySource.read(@source.path, names).reject { |_name, bytes| bytes.empty? }]
      end
    end

    # The files of the ruby of the sizes of those files, by their SHA-256.
    private def by_digest
      sizes = sources.values.flat_map { |files| files.values.map(&:bytesize) }.uniq
      @files.select { |path| sizes.include?(@bytes.call(path).bytesize) }.group_by { |path| Digest::SHA256.hexdigest(@bytes.call(path)) }
    end
  end
end
