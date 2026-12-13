# frozen_string_literal: true

require "digest"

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

    # A link that stands for a license, as {CC0}[https://...] does.
    LINK = /\{[^{}]*\}\[(https?:[^\]\s]+)\]/

    # A line of a quoted block that gives a copyright, as each block of a
    # library's terms starts with its own.
    COPYRIGHT = /\A(?:portions\s+)?(?:copyright\b|\(c\)|©)/i

    # The line that starts a quoted block.
    QUOTE = ">>>"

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

    # The SHA-256 of the words of the section +name+, which a person who
    # read the section pins (inputs/licenses.yml, legal_sections): its
    # text with its whitespace and quoting set aside, since the Boost
    # section's blank lines lost their trailing spaces in ruby/ruby
    # e6762d23cb without a word changing.
    def section_digest(name)
      Digest::SHA256.hexdigest(words(sections.fetch(name).reject { |line| line.strip == QUOTE }))
    end

    # The terms of +entry+, as a text that is the same for two entries
    # exactly when their terms are, or nil when they refer to a section
    # whose words +pins+ (section_digest by name) doesn't pin. Their
    # prose and quoted text count word for word, but for what can differ
    # between entries with the same terms: the name of the entry's own
    # code in its prose, as in "Thor is under the following license.";
    # a link's label; and in a quoted block of a pinned section's words or
    # of a reference to it alone, whether it quotes or refers, and the
    # copyright lines it starts with.
    def terms(entry, pins)
      own = entry.paths.map { |path| File.basename(path, ".*").downcase }
      texts = paragraphs(entry.lines).map { |kind, lines| (kind == :quote) ? quoted(lines, pins) : normalize(words(lines), pins, own) }
      texts.join(" | ") unless texts.include?(nil)
    end

    # A quoted block: a pinned section's name when, after its copyright
    # lines, it holds that section's words or a reference to it and
    # nothing else, or else all its words. A block of other terms keeps
    # its copyright lines, since only the terms of a pinned section are
    # known apart from who holds the copyright: the terms of Ruby's IBM
    # tables are their copyright line, whose license the map takes from
    # elsewhere.
    private def quoted(lines, pins)
      terms = words(lines.drop_while { |line| line.strip.empty? || COPYRIGHT.match?(line.strip) })
      pinned = pins.keys.find { |name| pinned?(name, pins) && (Digest::SHA256.hexdigest(terms) == pins[name] || terms == reference_to(name, terms)) }
      return "§#{pinned}" if pinned

      whole = normalize(words(lines), pins, [])
      "> #{whole}" if whole
    end

    # Whether LEGAL's section +name+ has the words +pins+ pins for it.
    private def pinned?(name, pins)
      sections.key?(name) && section_digest(name) == pins[name]
    end

    # +text+ when it is one reference to the section +name+ and nothing
    # else.
    private def reference_to(name, text)
      text if text.match?(/\A#{REFERENCE}\z/) && text[REFERENCE, 1].to_s.tr("+", " ") == name
    end

    private def normalize(text, pins, own)
      unpinned = false
      text = text.gsub(REFERENCE) do
        name = Regexp.last_match(1).to_s.tr("+", " ")
        unpinned ||= !pinned?(name, pins)
        "§#{name}"
      end
      return nil if unpinned

      text.gsub(LINK, '<\1>').split.map { |word| own.include?(word.downcase) ? "<own>" : word }.join(" ")
    end

    private def words(lines)
      lines.join(" ").split.join(" ")
    end

    # The paragraphs of an entry's terms, each :prose or :quote with its
    # lines: a quoted block is the lines after >>> that are blank or more
    # indented than it.
    private def paragraphs(lines)
      lines.each_with_object([]) do |line, found|
        indent = line[/\A\s*/].to_s.size
        kind, block, quote = found.last
        next block << line if kind == :quote && (line.strip.empty? || indent > quote)
        next found << [:quote, [], indent] if line.strip == QUOTE
        next found << [:between] if line.strip.empty?

        (kind == :prose) ? block << line : found << [:prose, [line]]
      end.select { |paragraph| paragraph.size > 1 }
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
