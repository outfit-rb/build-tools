# frozen_string_literal: true

require "open3"
require "rbconfig"
require_relative "test_helper"
require_relative "../tasks/ruby_spec"

# MSpec's configuration for ruby/spec, loaded as mspec-run
# loads it, in a process of its own, where a stand-in for MSpec
# (test/fixtures/mspec) shows what it changes.
class RubySpecConfigurationTest < Minitest::Test
  parallelize_me!

  FOLDER = File.expand_path("../tasks/ruby_spec", __dir__)
  STAND_IN = File.expand_path("fixtures/mspec", __dir__)

  # Loads the +configuration+ after the code +before+, runs +code+, and
  # returns what it wrote, and on standard error, and whether it succeeded.
  private def configured(configuration, code, before: "")
    out, err, status = Open3.capture3(RbConfig.ruby, "-I#{STAND_IN}", "-", File.join(FOLDER, configuration), stdin_data: "#{before}\nload ARGV.first\n#{code}")
    [out, err, status.success?]
  end

  def test_an_example_that_skips_itself_is_in_the_results_once
    out, err, = configured("results.mspec", <<~'RUBY')
      result = MSpec.protect("outer") { MSpec.protect(nil) { raise SkippedSpecError, "requires a terminal" } }
      MSpec.reported.each { |action, state| puts "#{action} #{state.exception.class}: #{state.exception.message} (#{state.location.inspect})" }
      puts "outer passed: #{result}, skips left: #{MSpec.skips.size}"
    RUBY

    assert_empty err
    assert_equal "exception SkippedSpecError: requires a terminal (nil)\nouter passed: true, skips left: 0\n", out
  end

  def test_an_example_that_passes_reports_nothing
    out, = configured("results.mspec", "p MSpec.protect(nil) { :passed }, MSpec.reported")

    assert_equal "true\n[]\n", out
  end

  # ruby/spec's guards leave out an example of what a Ruby lacks, and
  # MSpec's results say nothing of it, so they end with those that started.
  # A description can hold anything, quotes and Ruby's interpolation too.
  def test_the_results_end_with_each_example_that_started
    out, err, = configured("results.mspec", <<~'RUBY')
      started = MSpec.registered.filter_map { |action, object| object if action == :before }
      ['String#crypt hashes', 'String#% formats "a" with #{x}'].each { |description| started.each { |each| each.before(Struct.new(:description).new(description)) } }
      YamlFormatter.new.finish
    RUBY

    assert_empty err
    assert_equal ["core: String#crypt hashes", "core: String#% formats \"a\" with \#{x}"],
      RubySpec::Result.parse("core", "#{out}files: 1\nexamples: 2\nfailures: 0\nerrors: 0\n").started
  end

  WITHOUT_FORK = "Process.singleton_class.undef_method(:fork) if Process.respond_to?(:fork)"

  def test_only_what_sets_up_a_spec_file_may_start_a_program_on_ios
    out, err, = configured("ios.mspec", <<~'RUBY', before: WITHOUT_FORK)
      State = Struct.new(:description)
      state = State.new("Etc.getgrgid raises")
      said = [["at first", ENV["SPEC_PROGRAMS"]]]
      %i[load before after].each do |action|
        arguments = (action == :load) ? [] : [state]
        MSpec.registered.each { |registered, object| object.public_send(action, *arguments) if registered == action }
        said << [action, ENV["SPEC_PROGRAMS"]]
      end
      said.each { |action, value| puts "#{action}: #{value.inspect}" }
      puts RUBY_EXE == RbConfig.ruby
    RUBY

    assert_equal "at first: nil\nload: \"start\"\nbefore: nil\nafter: \"start\"\ntrue\n", out
    assert_equal "starting: Etc.getgrgid raises\n", err
  end

  # Runs, under ios.mspec, the hooks MSpec runs before and after an
  # example around +example+, then reports +failure+, an exception, as
  # that example's, and returns what was reported of it.
  private def reported(failure, example:, before: "")
    out, err, passed = configured("ios.mspec", <<~RUBY, before: "#{WITHOUT_FORK}\n#{LAST_STATUS}\n#{before}")
      hooks = ->(action, *arguments) { MSpec.registered.each { |registered, object| object.public_send(action, *arguments) if registered == action } }
      hooks.call(:load)
      hooks.call(:before, Struct.new(:description).new("an example"))
      #{example}
      MSpec.actions(:exception, ExceptionState.new(nil, nil, #{failure}))
      MSpec.reported.each { |_, state| puts "\#{state.exception.class}: \#{state.exception.message}" }
    RUBY
    assert passed, err
    out
  end

  # Process.last_status, which a test sets to what a spawn that Ruby
  # failed itself leaves, or to what a program that ran leaves.
  LAST_STATUS = <<~RUBY
    Status = Struct.new(:pid)
    def Process.last_status = $status
    def refused_spawn = $status = Status.new(-1)
  RUBY

  # simulator_device.c sets this when it refuses a program, and Ruby's
  # spawn and system, which reach none of its calls, leave a status with
  # the pid -1.
  REFUSALS = { "by simulator_device.c" => 'ENV["SPEC_PROGRAMS"] = "refused"', "by Ruby" => "refused_spawn" }.freeze

  def test_an_example_that_fails_for_want_of_its_refused_program_is_a_skipped_one
    failures = [
      'SpecExpectationNotMetError.new("Expected nil ==\ntrue")',
      "SpecExpectationNotFoundError.new('no expectation')",
      "Errno::EPERM.new('echo')",
      "IOError.new('closed stream')",
    ]

    REFUSALS.each do |refusal, program|
      failures.each do |failure|
        assert_match(/\ASkippedSpecError: iOS lets no app start a program, and without it: /, reported(failure, example: program), "#{failure} #{refusal}")
      end
    end
    assert_equal "SkippedSpecError: iOS lets no app start a program, and without it: Expected nil == true\n",
      reported('SpecExpectationNotMetError.new("Expected nil ==\ntrue")', example: "refused_spawn")
  end

  def test_an_example_that_fails_for_another_reason_after_its_program_was_refused_still_fails
    REFUSALS.each do |refusal, program|
      assert_equal "TypeError: no implicit conversion\n", reported("TypeError.new('no implicit conversion')", example: program), refusal
    end
  end

  def test_an_example_that_starts_no_program_fails_whatever_an_earlier_one_started
    earlier = "refused_spawn\nENV['SPEC_PROGRAMS'] = 'refused'"
    failure = "SpecExpectationNotMetError.new('unmet')"

    assert_equal "SpecExpectationNotMetError: unmet\n", reported(failure, example: "", before: earlier)
    assert_equal "SpecExpectationNotMetError: unmet\n", reported(failure, example: "$status = Status.new(4242)")
  end

  # MSpec runs an after :all, and loads the next spec file, outside any
  # example.
  def test_a_failure_after_an_example_fails_though_that_example_spawned
    failure = "SpecExpectationNotMetError.new('unmet')"

    assert_equal "SpecExpectationNotMetError: unmet\n", reported(failure, example: "refused_spawn\nhooks.call(:after, nil)")
  end

  # Each example that calls MSpec's ruby_exe skips itself, and says what it
  # would have started, for whoever lists it.
  def test_an_example_that_starts_a_ruby_skips_itself_on_ios_and_says_which
    out, = configured("ios.mspec", <<~RUBY, before: WITHOUT_FORK)
      begin
        ruby_exe("puts $_", options: "-n", args: "< names", escape: false)
      rescue SkippedSpecError => e
        puts e.message
      end
    RUBY

    assert_equal "iOS lets no app start a program: ruby -n -e \"puts $_\" < names\n", out
  end

  def test_an_ios_ruby_that_offers_fork_doesnt_run
    _, err, passed = configured("ios.mspec", "", before: "def Process.fork; end")

    refute passed
    assert_includes err, "the iOS ruby offers Process.fork, which no app on an iPhone can call"
  end
end
