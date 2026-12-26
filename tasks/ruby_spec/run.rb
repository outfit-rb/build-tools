# frozen_string_literal: true

require "fileutils"
require_relative "exceptions"

module RubySpec
  # What one run of all of ruby/spec found of one of a platform's rubies:
  # the +name+ a report gives the platform, or the phone's device; the
  # +flags+ Ruby ran with; each directory's Result; the ruby's
  # MethodList; what is +listed+ for the platform, by the name of the
  # example or the method (Exceptions); and whether the run is +strict+:
  # whether a skip or an unimplemented method that isn't listed fails it
  # (UNLISTED_FAILS).
  Run = Data.define(:name, :flags, :results, :method_list, :listed, :strict) do
    # Whether nothing that isn't listed fails the ruby.
    def passed?
      faults.empty?
    end

    # What fails the ruby, as #unlisted gives it: each example that failed
    # and isn't listed, and in a strict run each skip and method too.
    def faults
      strict ? unlisted.values.flatten : unlisted.fetch(:failed)
    end

    # What isn't listed, a line for each: the examples that failed, each
    # with what MSpec said of it on the lines after; those that skipped
    # themselves, with why; and the methods that the ruby defines and
    # doesn't implement.
    def unlisted
      {
        failed: (failed - listed.keys).map { |example| "failed on #{where}, with no reason in #{Exceptions::PATH}: #{example}\n#{indented(messages.fetch(example))}" },
        skipped: (skipped - listed.keys).map { |example| "skipped on #{where}, with no reason in #{Exceptions::PATH}: #{example} (#{messages.fetch(example)[SKIP, :why]})" },
        lacking: (method_list.unimplemented - listed.keys).map { |method| "not implemented on #{where}, with no reason in #{Exceptions::PATH}: #{method}" },
      }
    end

    # A line for each thing that is listed and that the ruby did after all,
    # though it varies in no run: an example that neither failed nor
    # skipped, or a method that it implements. An example of a directory
    # whose run left no results is judged by the failure of that run alone.
    def outdated
      directories = DIRECTORIES - read
      expected = listed.reject { |each, entry| entry.varies || directories.include?(each[/\A\w+(?=: )/]) }.keys
      (expected - failed - skipped - method_list.unimplemented).map do |each|
        "listed in #{Exceptions::PATH} for #{name}, and passed or implemented, or Ruby no longer has it: #{each}"
      end
    end

    # A line for each difference between this run, of a platform's default
    # ruby, and +opt_in+, the same run of its opt-in ruby: an example that
    # ran in one alone, in the directories that both ran, and a method
    # that one alone implements. ruby/spec's guards leave out an example
    # of what a Ruby lacks, and MSpec says nothing of it, so nothing in
    # one run shows it. In a strict run, one that skipped itself didn't run,
    # unless it is listed as varying.
    def differences(opt_in)
      directories = read & opt_in.read
      alone("runs the example", ran(directories), opt_in.ran(directories)) +
        alone("implements the method", method_list.implemented, opt_in.method_list.implemented)
    end

    # Says on +out+ what the run found, with GitHub's workflow commands: an
    # error for each fault, and a warning for whatever else isn't listed or
    # is out of date in the file. A person has to put the file right, so
    # what is out of date in it goes to the file +record+ too, and so does
    # each skip that isn't listed.
    def report(record:, out: $stdout)
      out.puts "ruby/spec on the #{name} ruby#{options}:"
      results.each { |result| out.puts "  #{result.counts}" }
      stale = unlisted.fetch(:skipped) + outdated
      (outdated + unlisted.values.flatten - faults).each { |line| out.puts "::warning::#{line}" }
      unless stale.empty?
        FileUtils.mkdir_p(File.dirname(record))
        File.write(record, stale.map { |line| "#{line}\n" }.join, mode: "a")
      end
      faults.each { |line| out.puts "::error::#{line}" }
    end

    # The directories whose runs left results to read.
    protected def read
      results.select(&:read?).map(&:directory)
    end

    # The examples of +directories+ that ran: that started, and in a strict
    # run didn't skip themselves, unless they are listed as varying.
    protected def ran(directories)
      left_out = strict ? skipped.reject { |example| listed[example]&.varies } : []
      results.select { |result| directories.include?(result.directory) }.flat_map(&:started) - left_out
    end

    # A line for each of the names that only one of the rubies has, of
    # +default+, the default ruby's, and +opt_in+, the opt-in ruby's, and
    # what that ruby +does+. Two examples can have one name.
    private def alone(does, default, opt_in)
      { "default" => [default, opt_in], "opt-in" => [opt_in, default] }.flat_map do |ruby, (names, others)|
        counts = others.tally
        names.tally.select { |each, count| count > counts.fetch(each, 0) }.keys.map { |each| "on #{where}, only the #{ruby} ruby #{does} #{each}" }
      end
    end

    # The platform or device, with the options Ruby ran with.
    private def where = "#{name}#{options}"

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
