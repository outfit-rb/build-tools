# frozen_string_literal: true

require "fileutils"
require_relative "exceptions"

module RubySpec
  # What one run of all of ruby/spec found of one of a platform's rubies:
  # the +name+ a report gives the platform, or the phone's device; the
  # +flags+ Ruby ran with; each directory's Result; the ruby's
  # MethodList; and the examples +listed+ for the platform, by example
  # (Exceptions).
  Run = Data.define(:name, :flags, :results, :method_list, :listed) do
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

    # A line for each difference between this run, of a platform's default
    # ruby, and +opt_in+, the same run of its opt-in ruby: an example that
    # started in one alone, in the directories that both ran, and a method
    # that one alone implements. ruby/spec's guards leave out an example
    # of what a Ruby lacks, and MSpec says nothing of it, so nothing in
    # one run shows it.
    def differences(opt_in)
      directories = read & opt_in.read
      alone("runs the example", started(directories), opt_in.started(directories)) +
        alone("implements the method", method_list.implemented, opt_in.method_list.implemented)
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
    protected def read
      results.select(&:read?).map(&:directory)
    end

    # The examples of +directories+ that started.
    protected def started(directories)
      results.select { |result| directories.include?(result.directory) }.flat_map(&:started)
    end

    # A line for each of the names that only one of the rubies has, of
    # +default+, the default ruby's, and +opt_in+, the opt-in ruby's, and
    # what that ruby +does+. Two examples can have one name.
    private def alone(does, default, opt_in)
      { "default" => [default, opt_in], "opt-in" => [opt_in, default] }.flat_map do |ruby, (names, others)|
        counts = others.tally
        names.tally.select { |each, count| count > counts.fetch(each, 0) }.keys.map { |each| "on #{name}#{options}, only the #{ruby} ruby #{does} #{each}" }
      end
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
