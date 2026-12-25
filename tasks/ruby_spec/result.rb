# frozen_string_literal: true

require "yaml"

module RubySpec
  # What MSpec found in one directory: its counts, the examples that
  # failed or raised, those that skipped themselves, and those that
  # started (results.mspec), each named for the directory and its
  # description, and what MSpec said of each that failed or skipped, by
  # name.
  Result = Data.define(:directory, :files, :examples, :failures, :errors, :failed, :skipped, :started, :messages) do
    # The result in +text+, as MSpec's YAML formatter writes it, of the
    # run of +directory+. The formatter writes each exception with
    # String#inspect, which escapes a # before {, $, or @ as \#, an escape
    # YAML doesn't have, so the # goes back first. Raises RubySpec::Error
    # when the text is no YAML, or doesn't end with the examples that
    # started, as when MSpec stopped before it wrote them.
    def self.parse(directory, text)
      data = begin
        YAML.safe_load(text.to_s.gsub(/\\#(?=[{$@])/, "#"))
      rescue Psych::SyntaxError => e
        raise Error, "MSpec's results for #{directory} are no YAML: #{e.message}"
      end
      raise Error, "MSpec wrote no results for #{directory}" unless data.is_a?(Hash) && data.key?("started")

      found = Array(data["exceptions"]).each_with_object({}) do |exception, found|
        line = exception.lines.map(&:chomp).find { |each| each.end_with?(" FAILED", " ERROR") }
        (found["#{directory}: #{line.sub(/ (?:FAILED|ERROR)\z/, '')}"] ||= []) << exception.chomp if line
      end
      skipped, failed = found.partition { |_, exceptions| exceptions.all?(SKIP) }.map { |some| some.map(&:first).sort }
      new(directory:, files: data.fetch("files"), examples: data.fetch("examples"), failures: data.fetch("failures"),
        errors: data.fetch("errors") - found.values.flatten.grep(SKIP).size, failed:, skipped:,
        started: Array(data["started"]).map { |description| "#{directory}: #{description}" },
        messages: found.transform_values { |each| each.join("\n\n") })
    end

    # The result of a run of +directory+ that left nothing to read, for
    # the +error+ that says why.
    def self.unreadable(directory, error)
      name = "#{directory}: MSpec's run"
      new(directory:, files: 0, examples: 0, failures: 0, errors: 1, failed: [name], skipped: [], started: [], messages: { name => error.message })
    end

    # What a report says of the directory.
    def counts
      "#{directory}: #{files} files, #{examples} examples, #{failures} failures, #{errors} errors" \
        "#{", #{skipped.size} skipped" unless skipped.empty?}"
    end

    # Whether MSpec ran the directory and left results to read.
    def read?
      files.positive?
    end
  end

  # What MSpec's results hold of an example that skipped itself: after its
  # description, the exception MSpec skips with, and why.
  SKIP = /^.* ERROR\nSkippedSpecError: (?<why>.*)$/
end
