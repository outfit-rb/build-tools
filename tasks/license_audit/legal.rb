# frozen_string_literal: true

class LicenseAudit
  # Ruby's LEGAL, read in the form it has had since ruby/ruby 2225aa987f
  # (2020): after a preamble, entries, each one or more paths in
  # brackets, each on a line of its own, then the terms of their code;
  # and at the end, sections, each headed == NAME, that the terms of an
  # entry can refer to, as {MIT License}[rdoc-ref:@MIT+License] does.
  class Legal
    # The paths of one entry, as LEGAL writes them, and the lines of
    # their terms.
    Entry = Data.define(:paths, :lines)

    PATH = /\A\[(.+)\]\s*\z/
    SECTION = /\A== (.+?)\s*\z/

    # A reference to a section, in the syntax LEGAL has used since
    # ruby/ruby 67bdb7aaba (2024) and in the one before it, each giving
    # the section's name with + for each space.
    REFERENCE = /\{[^{}]*\}\[rdoc-(?:ref:@|label:label-)([^\]\s]+)\]/

    attr_reader :entries, :sections

    def initialize(text)
      @entries = []
      @sections = {}
      text.each_line(chomp: true) { |line| read(line) }
    end

    # Every path LEGAL lists, each once, in its order.
    def paths
      entries.flat_map(&:paths).uniq
    end

    # Why the audit can't read LEGAL, or nil when it can: when it lists
    # no path, when an entry gives its paths no terms, or when terms refer
    # to a section LEGAL doesn't have. Any of these says LEGAL's form has
    # changed, and its paths and terms may then be other than they read.
    def unreadable
      return "it lists no path in brackets" if entries.empty?

      bare = entries.find { |entry| entry.lines.join.strip.empty? }
      return "#{bare.paths.join(', ')} come with no terms" if bare

      missing = entries.flat_map { |entry| entry.lines.join("\n").scan(REFERENCE).flatten }.map { |name| name.tr("+", " ") }.uniq - sections.keys
      "its terms refer to #{missing.map { |name| "the section #{name}" }.join(' and ')}, which it doesn't have" unless missing.empty?
    end

    # A path's line starts an entry, unless it follows another path's
    # with no terms between, as several paths share one entry's terms. A
    # section's heading starts a section, which runs to the next.
    private def read(line)
      if (name = line[SECTION, 1])
        @section = @sections[name] = []
      elsif @section
        @section << line
      elsif (path = line[PATH, 1])
        start(path)
      else
        @entries.last&.lines&.push(line)
      end
    end

    private def start(path)
      last = @entries.last
      if last && last.lines.join.strip.empty?
        last.paths << path
      else
        @entries << Entry.new(paths: [path], lines: [])
      end
    end
  end
end
