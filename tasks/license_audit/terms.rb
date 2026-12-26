# frozen_string_literal: true

require_relative "comments"

class LicenseAudit
  # The words that give the terms of code, as source files write them, which
  # inputs/licenses.yml's terms lists with the license each gives, and what
  # they say of a comment: whose copyright it states, under which terms.
  #
  # Words are compared, and nothing else: capitals, punctuation, quotes, and
  # line breaks differ among copies of one license.
  class Terms
    # One entry of the list: its words, as a file gives them, and the
    # license they give, or why they give none (+why+), when the notices
    # carry them only with +carry+. +path+ is the file of the notices that
    # holds the words of an entry that names it, in place of words of its
    # own.
    Term = Data.define(:license, :words, :why, :carry, :path) do
      def self.from_map(entry, notices)
        path = entry["text"]
        new(license: entry["license"], words: path ? File.read(File.join(notices, path), encoding: "UTF-8") : entry.fetch("words"), why: entry["why"],
          carry: entry.fetch("carry") { entry.key?("license") }, path:)
      end

      # The words, as the comments they are looked for in are written
      # (Terms.words).
      def plain
        Terms.words(words)
      end
    end

    # What a comment says: the lines that state a copyright, the entries of
    # the list whose words it holds, and what is left when it still speaks
    # of copyright or terms, or nil.
    Reading = Data.define(:copyrights, :terms, :unknown) do
      # The licenses the comment gives, each an SPDX expression.
      def licenses
        terms.filter_map(&:license).uniq
      end
    end

    # A line that states a copyright: the word or its sign, and then a year,
    # another sign, or a name. A license's own words on copyright, such as
    # "copyright notice" and "COPYRIGHT HOLDERS", state none.
    STATES = /(?<![[:alnum:]_])(?:(?:portions )?copyright\b[\s,:]*(?:\(c\)|©|\d{4}|by |(?-i:(?!Copyright)[A-Z][\w.]+ ))|\(c\)\s*(?:copyright\b|\d{4})|©\s*\d{4}).*/i
    SPEAKS_OF = /copyright\s+(?:this\s+file|notices?|holders?|owners?|licen[sc]es?|statements?|law|and|is|in|interest|of|string|or|to|for|protection)\b|above copyright/i

    # What a statement holds beside the name of whoever holds the copyright.
    NAMELESS = /copyright|\(c\)|©|all rights reserved|\band\b|\bby\b|present|[^[:alpha:]]/i

    # What takes the place of an entry's words in a comment's.
    BREAK = " | "

    # The words of +text+, in lower case, with one space between them.
    def self.words(text)
      text.downcase.gsub(/[^a-z0-9]+/, " ").strip
    end

    # The entries +list+ of the map's terms, whose texts are files of the
    # folder +notices+. A longer entry comes first, so that no other takes
    # part of its words.
    def initialize(list, notices:)
      @terms = list.map { |entry| Term.from_map(entry, notices) }.map { |term| [term, " #{term.plain} "] }.sort_by { |_term, plain| -plain.size }
    end

    # What the comment whose lines are +lines+ says.
    def read(lines)
      copyrights, rest = statements(lines)
      left = " #{Terms.words(rest.join(' '))} "
      found = @terms.filter_map { |term, plain| term if left.gsub!(plain, BREAK) }
      unknown = left.split(BREAK.strip).map(&:strip).grep(Comments::SPEAKS).join(" ... ")
      Reading.new(copyrights:, terms: found, unknown: unknown.empty? ? nil : unknown)
    end

    # The statements of copyright in +lines+, each on one line, and the
    # lines that hold none. A statement goes on to the next line when it
    # has no name yet, or ends with a comma.
    private def statements(lines)
      stated = [] # : Array[String]
      open = false
      rest = lines.reject do |line|
        next ((stated.last << " " << line) && (open = unfinished?(stated.last))) || true if open && !line.empty?

        statement = line[STATES] unless line.match?(SPEAKS_OF)
        stated << +statement if statement
        open = !statement.nil? && unfinished?(statement)
        statement
      end
      [stated.map { |statement| statement.split.join(" ") }, rest]
    end

    private def unfinished?(statement)
      statement.rstrip.end_with?(",") || statement.gsub(NAMELESS, "").size < 2
    end
  end
end
