# frozen_string_literal: true

require "uri"

class ReleaseDocs
  # Reasons for which rubies fail, skip, or lack something, each with its
  # evidence and the groups of exceptions that rest on it, in the form
  # that RubySpec::Exceptions gives them, and how a page shows them.
  class ExceptionList
    # The heading of a table of each kind of exception.
    KINDS = { "examples" => "Example", "methods" => "Method" }.freeze

    # How many rows a table has at most that the page shows unfolded. An
    # app on an iPhone starts no program, and so many examples start one
    # that their tables, unfolded, would bury the reasons between them.
    UNFOLDED = 10

    # A link to an issue, or to a comment on one.
    ISSUE = %r{\Ahttps://github\.com/(?<repository>[^/]+/[^/]+)/issues/(?<number>\d+)(?:#issuecomment-(?<comment>\d+))?\z}

    def initialize(reasons)
      @reasons = reasons
    end

    # The list of the groups for whose platforms the block is true, each
    # under its reason. A reason with no such group is left out.
    def select
      ExceptionList.new(@reasons.filter_map do |reason|
        groups = reason.fetch("exceptions").select { |group| yield group.fetch("platforms") }
        reason.merge("exceptions" => groups) unless groups.empty?
      end)
    end

    # The names of the platforms that any of the exceptions are of.
    def platforms = groups.flat_map { |group| group.fetch("platforms") }.uniq

    # Whether it has no exception.
    def empty? = @reasons.empty?

    # How many exceptions of +kind+, examples or methods, it has.
    def count(kind) = groups.sum { |group| group.fetch(kind, {}).size }

    # Each reason that has exceptions of +kinds+: what it says, whether it
    # varies, its evidence, and a table of the exceptions of each kind.
    # Empty when there are none.
    def to_markdown(kinds = KINDS.keys)
      @reasons.filter_map do |reason|
        tables = kinds.filter_map { |kind| table(kind, reason.fetch("exceptions").map { |group| group.fetch(kind, {}) }.reduce(:merge)) }
        next if tables.empty?

        varies = "This happens only on some computers, or in some runs.\n" if reason["varies"]
        evidence = "Evidence: #{reason.fetch('evidence').map { |url| "[#{label(url)}](#{url})" }.join(', ')}\n"
        ["#{reason.fetch('because').strip}\n", *varies, evidence, *tables].join("\n")
      end.join("\n")
    end

    private def groups = @reasons.flat_map { |reason| reason.fetch("exceptions") }

    # The table of +exceptions+ of +kind+, each with its sentence, folded
    # when it is long, or nil when there are none.
    private def table(kind, exceptions)
      return if exceptions.empty?

      rows = exceptions.map { |each, sentence| "| #{cell(code(each))} | #{cell(sentence)} |\n" }
      table = "| #{KINDS.fetch(kind)} | What it does |\n| - | - |\n#{rows.join}"
      return table unless rows.size > UNFOLDED

      "<details>\n<summary>#{rows.size} #{kind}</summary>\n\n#{table}\n</details>\n"
    end

    # +text+ in a cell of a table, where a bar would end the cell, even in
    # a code span.
    private def cell(text) = text.gsub("|", "\\\\|")

    # What a link to the evidence at +url+ says: the issue, or the name of
    # the file or page, or the site alone.
    private def label(url)
      if (issue = ISSUE.match(url))
        return "#{issue[:repository]}##{issue[:number]}#{" (comment #{issue[:comment]})" if issue[:comment]}"
      end

      uri = URI(url)
      name = File.basename(uri.path)
      name.empty? ? uri.host : code(name)
    end

    # +text+ as a Markdown code span, whose fence is longer than any run
    # of backticks in the text.
    private def code(text)
      runs = text.scan(/`+/)
      return "`#{text}`" if runs.empty?

      fence = "`" * (runs.map(&:size).max + 1)
      "#{fence} #{text} #{fence}"
    end
  end
end
