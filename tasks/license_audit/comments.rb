# frozen_string_literal: true

class LicenseAudit
  # The comments of a source file that speak of copyright or of terms, in
  # any of the languages a ruby's code is written in: C, Rust, Ruby, Perl,
  # assembly, and the formats of its data files, which each start a comment
  # with one of a few marks. A file whose whole text is a license, such as
  # LICENSE-MIT, is one comment.
  #
  # Comments with only blank lines between them are one, since Bison's
  # skeleton gives the GPL in one comment and the exception to it in the
  # next.
  class Comments
    # What a comment says when it gives a copyright or terms: more than the
    # word license, which RubyGems' code and documentation use of the
    # licenses of gems.
    SPEAKS = Regexp.union(
      /(?<![[:alnum:]_])copyright|©|public domain|rights reserved|spdx.license/i,
      /permission (?:is (?:hereby |granted|given)|to use)|re[- ]?distribut(?:e|ions?)\b|licen[sc]ed|licen[sc]es?:|\bl?gpl\b|gnu general/i,
      /(?:under|with|by|of|see|to) (?:the |its |a |an |this |same )*(?:[\w'"()-]+ ){0,4}licen[sc]e/i,
      /under (?:the |these |its )?(?:same |following )?terms|terms of use|freely (?:available|distribut|granted|usable)/i,
    )

    # A word of each of those, in bytes, to leave out what has none of them
    # before SPEAKS, which takes some ten times as long, reads it.
    MENTIONS = /copyright|\xC2\xA9|public domain|reserved|licen[sc]|permission|distribut|gpl|gnu general|freely|terms/in

    # The names of the files that are a license, or a notice, from their
    # first line to their last.
    WHOLE = /\A(?:LICEN[CS]E|COPYING|COPYRIGHT|BSDL|NOTICE|LEGAL|MIT-LICENSE|PSFL|license_of_)(?!.*\.rb\z)/

    # The start of a block comment, and the marks that start a comment that
    # ends with its line. A # that C's preprocessor reads starts none.
    BLOCK = %r{\A\s*/\*}
    LINE = %r{\A\s*(?:/{2,}[/!]?|\#+!?|;+|dnl\b|--+|%+)(?=\s|\z|[A-Za-z(*=©])(.*)\z}
    DIRECTIVE = /\A\s*#\s*(?:include|define|if|ifdef|ifndef|endif|else|elif|undef|pragma|error|warning|line)\b/

    # A comment after code on its line.
    BESIDE = %r{(?<![:"'])(?:/\*|//)\s+(.*?)(?:\*/|\z)}

    # A comment's first line in its file, counted from 1, and its lines
    # without the marks.
    Comment = Data.define(:line, :lines) do
      def speaks?
        text = lines.join(" ")
        MENTIONS.match?(text.b) && SPEAKS.match?(text)
      end
    end

    # The comments of the file +name+, whose bytes are +bytes+, that speak
    # of copyright or terms.
    def self.in(name, bytes)
      return [] unless MENTIONS.match?(bytes.b) && !bytes.b.byteslice(0, 8000).to_s.include?("\0")

      text = decoded(bytes)
      comments = WHOLE.match?(File.basename(name)) ? [Comment.new(line: 1, lines: text.lines.map(&:strip))] : new(text).all
      comments.select(&:speaks?)
    end

    # +bytes+ as text: UTF-8, or else Latin-1, in which each byte is a
    # character.
    def self.decoded(bytes)
      text = bytes.dup.force_encoding(Encoding::UTF_8)
      text = text.force_encoding(Encoding::ISO_8859_1).encode(Encoding::UTF_8) unless text.valid_encoding?
      text.gsub("\r\n", "\n")
    end

    def initialize(text)
      @lines = text.split("\n", -1)
    end

    # Every comment of the text.
    def all
      @found = []
      @open = nil
      at = 0
      at += read(at) while at < @lines.size
      close
      @found
    end

    # Reads the line at +at+, and the rest of the comment that starts on it,
    # and returns how many lines that was.
    private def read(at)
      line = @lines.fetch(at)
      if (closing = { BLOCK => "*/", /\A=begin\b/ => /\A=end\b/ }.find { |start, _end| start.match?(line) }&.last)
        block(at, closing)
      else
        one(at, line)
        1
      end
    end

    private def block(at, closing)
      last = (at...(@lines.size)).find { |index| @lines.fetch(index).sub(%r{\A\s*/\*}, "").index(closing) } || (@lines.size - 1)
      add(at, @lines[at..last].to_a.map { |line| line.sub(%r{\A\s*/\*+[!-]?|\A=(?:begin|end)\b}, "").sub(%r{\*+/.*\z}, "").sub(/\A\s*\*+(?=\s|\z)/, "").strip })
      last - at + 1
    end

    private def one(at, line)
      if line.strip.empty? then @open&.lines&.push("")
      elsif (text = !DIRECTIVE.match?(line) && line[LINE, 1]) then add(at, [text.strip])
      else
        close
        beside = line[BESIDE, 1]
        @found << Comment.new(line: at + 1, lines: [beside.strip]) if beside
      end
    end

    private def add(at, lines)
      @open ||= Comment.new(line: at + 1, lines: [])
      @open.lines.concat(lines)
    end

    private def close
      @found << @open if @open
      @open = nil
    end
  end
end
