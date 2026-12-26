# frozen_string_literal: true

class ReleaseDocs
  # Reasons for which rubies fail, skip, or lack something, each with its
  # evidence and the groups of exceptions that rest on it, in the form
  # that RubySpec::Exceptions gives them, and how a page shows them.
  class ExceptionList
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

    # How many exceptions of +kind+, examples or methods, it has.
    def count(kind) = groups.sum { |group| group.fetch(kind, {}).size }

    # Each reason that has exceptions of +kinds+: what it says, its
    # evidence, and each exception with its sentence.
    def to_markdown(kinds)
      parts = @reasons.filter_map do |reason|
        listed = kinds.product(reason.fetch("exceptions")).flat_map { |kind, group| group.fetch(kind, {}).map { |each, sentence| "- #{code(each)}: #{sentence}\n" } }
        next if listed.empty?

        evidence = reason.fetch("evidence").map { |url| "<#{url}>" }.join(", ")
        ["#{reason.fetch('because').strip}\n", *("Only on some computers or in some runs.\n" if reason["varies"]), "Evidence: #{evidence}\n", listed.join].join("\n")
      end
      parts.empty? ? "Nothing is listed for this platform.\n" : parts.join("\n")
    end

    private def groups = @reasons.flat_map { |reason| reason.fetch("exceptions") }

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
