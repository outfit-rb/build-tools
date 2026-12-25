# frozen_string_literal: true

require "fileutils"
require_relative "exceptions"

module RubySpec
  # What one run of all of ruby/spec found of one of a platform's rubies:
  # the +name+ a report gives the platform, or the phone's device; the
  # +flags+ Ruby ran with; each directory's Result; and the examples
  # +listed+ for the platform, by example (Exceptions).
  Run = Data.define(:name, :flags, :results, :listed) do
    # Whether each example that failed is listed.
    def passed?
      unexplained.empty?
    end

    # The examples that failed and aren't listed.
    def unexplained
      failed - listed.keys
    end

    # What is out of date in the platform's list, a line for each example:
    # those that skipped themselves and aren't listed, with why, and the
    # listed ones that neither failed nor skipped, though they do in every
    # run. An example of a directory whose run left no results is judged
    # by the failure of that run alone.
    def outdated
      skips = (skipped - listed.keys).map { |example| "skipped on #{name}, with no reason in #{Exceptions::PATH}: #{example} (#{messages.fetch(example)[SKIP, :why]})" }
      expected = listed.select { |example, entry| !entry.varies && read.include?(example[/\A\w+/]) }.keys
      skips + (expected - failed - skipped).map { |example| "listed in #{Exceptions::PATH} for #{name}, and passed, or ruby/spec no longer has it: #{example}" }
    end

    # Says on +out+ what the run found, with GitHub's workflow commands for
    # each failure that isn't listed, followed by what MSpec said of it,
    # and for each line of what is out of date in the list, which it adds
    # to the file +record+ too.
    def report(record:, out: $stdout)
      out.puts "ruby/spec on the #{name} ruby#{options}:"
      results.each { |result| out.puts "  #{result.counts}" }
      outdated.each { |line| out.puts "::warning::#{line}" }
      unless outdated.empty?
        FileUtils.mkdir_p(File.dirname(record))
        File.write(record, outdated.map { |line| "#{line}\n" }.join, mode: "a")
      end
      unexplained.each do |example|
        out.puts "::error::failed on #{name}#{options}, with no reason in #{Exceptions::PATH}: #{example}"
        out.puts indented(messages.fetch(example))
      end
    end

    # The directories whose runs left results to read.
    private def read
      results.select(&:read?).map(&:directory)
    end

    private def options
      " with #{flags.join(' ')}" unless flags.empty?
    end

    private def failed = results.flat_map(&:failed)

    private def skipped = results.flat_map(&:skipped)

    # What MSpec said of each example that failed or skipped, by example.
    private def messages = results.map(&:messages).reduce({}, :merge)

    # +message+ indented four spaces, with each blank line empty.
    private def indented(message)
      message.lines.map { |line| line.strip.empty? ? "\n" : "    #{line.chomp}\n" }.join
    end
  end
end
