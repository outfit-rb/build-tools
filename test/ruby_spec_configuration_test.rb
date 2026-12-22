# frozen_string_literal: true

require "open3"
require "rbconfig"
require_relative "test_helper"

# MSpec's configuration for ruby/spec in a phone's app, loaded as mspec-run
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
    out, err, = configured("phone.mspec", <<~'RUBY')
      result = MSpec.protect("outer") { MSpec.protect(nil) { raise SkippedSpecError, "requires a terminal" } }
      MSpec.reported.each { |action, state| puts "#{action} #{state.exception.class}: #{state.exception.message} (#{state.location.inspect})" }
      puts "outer passed: #{result}, skips left: #{MSpec.skips.size}"
    RUBY

    assert_empty err
    assert_equal "exception SkippedSpecError: requires a terminal (nil)\nouter passed: true, skips left: 0\n", out
  end

  def test_an_example_that_passes_reports_nothing
    out, = configured("phone.mspec", "p MSpec.protect(nil) { :passed }, MSpec.reported")

    assert_equal "true\n[]\n", out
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

  # simulator_device.c says when it refused a program.
  def test_an_example_that_fails_once_its_program_was_refused_is_a_skipped_one
    out, = configured("ios.mspec", <<~'RUBY', before: WITHOUT_FORK)
      failed = ExceptionState.new(nil, nil, RuntimeError.new("Expected \"\" ==\n\"foo\""))
      MSpec.actions(:exception, failed)
      ENV["SPEC_PROGRAMS"] = "refused"
      MSpec.actions(:exception, failed)
      MSpec.actions(:leave)
      MSpec.reported.each { |action, state| puts "#{action} #{state && "#{state.exception.class}: #{state.exception.message}"}" }
    RUBY

    assert_equal "exception RuntimeError: Expected \"\" ==\n\"foo\"\n" \
      "exception SkippedSpecError: iOS lets no app start a program, and without it: Expected \"\" == \"foo\"\nleave \n", out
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

  # expect_spec.rb requires expect, which the iOS ruby lacks, as it loads;
  # any other library a file requires still has to be there.
  WITHOUT_EXPECT = <<~RUBY
    module Kernel
      alias require_any require
      def require(name) = name == "expect" ? raise(LoadError, name) : require_any(name)
    end
  RUBY

  def test_the_spec_of_expect_loads_on_ios_without_it
    out, = configured("ios.mspec", <<~RUBY, before: "#{WITHOUT_FORK}\n#{WITHOUT_EXPECT}")
      puts require("expect")
      begin
        require "no-such-library"
      rescue LoadError => e
        puts e.class
      end
    RUBY

    assert_equal "false\nLoadError\n", out
  end

  def test_an_ios_ruby_that_offers_fork_doesnt_run
    _, err, passed = configured("ios.mspec", "", before: "def Process.fork; end")

    refute passed
    assert_includes err, "the iOS ruby offers Process.fork, which no app on an iPhone can call"
  end
end
