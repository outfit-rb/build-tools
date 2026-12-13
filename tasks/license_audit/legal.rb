# frozen_string_literal: true

class LicenseAudit
  # Ruby's LEGAL, read in the form it has had since ruby/ruby 2225aa987f
  # (2020): after a preamble, entries, each one or more paths in
  # brackets, each on a line of its own, then the terms of their code;
  # and at the end, sections, each headed == NAME, that the terms of an
  # entry can refer to.
  class Legal
    # The paths of one entry, as LEGAL writes them, and the lines of
    # their terms.
    Entry = Data.define(:paths, :lines)

    PATH = /\A\[(.+)\]\s*\z/
    SECTION = /\A== /

    attr_reader :entries

    def initialize(text)
      @entries = []
      text.each_line(chomp: true).take_while { |line| !SECTION.match?(line) }.each { |line| read(line) }
    end

    # Every path LEGAL lists, each once, in its order.
    def paths
      entries.flat_map(&:paths).uniq
    end

    # A path's line starts an entry, unless it follows another path's
    # with no terms between, as several paths share one entry's terms.
    private def read(line)
      path = line[PATH, 1]
      return @entries.last&.lines&.push(line) unless path

      last = @entries.last
      if last && last.lines.all? { |each| each.strip.empty? }
        last.paths << path
      else
        @entries << Entry.new(paths: [path], lines: [])
      end
    end
  end
end
