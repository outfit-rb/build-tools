# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/ruby_builder"

# What shows that a Windows ruby's YJIT compiles code.
class RubyBuilderYjitTest < Minitest::Test
  Yjit = RubyBuilder::Yjit

  # Records each command it is asked to run, with its environment.
  class Builder
    def ran = @ran ||= []

    def run(*command) = ran << command
  end

  def test_the_rust_of_a_platform_is_the_pins_or_none
    rust = { "rustc" => { "url" => "https://example.test/rustc.tar.xz" } }
    sources = { "ruby-build" => { "rust" => { "platforms" => { "x64-mingw-ucrt" => rust } } } }

    assert_equal rust, Yjit.rust(sources, "x64-mingw-ucrt")
    assert_nil Yjit.rust(sources, "aarch64-mingw-ucrt")
  end

  def test_a_ruby_that_holds_yjit_turns_it_on_as_it_runs_and_as_it_starts
    builder = Builder.new

    capture_io { Yjit.check(builder, "/r/bin/ruby.exe", held: true, env: { "PATH" => "/r/bin" }) }

    assert_equal [
      [{ "PATH" => "/r/bin" }, "/r/bin/ruby.exe", "-e", Yjit::ENABLING],
      [{ "PATH" => "/r/bin" }, "/r/bin/ruby.exe", "--yjit", "-e", Yjit::ENABLED],
    ], builder.ran
  end

  def test_a_ruby_whose_pins_give_no_rust_is_checked_to_hold_none
    builder = Builder.new

    Yjit.check(builder, "/r/bin/ruby.exe", held: false)

    assert_equal [[{}, "/r/bin/ruby.exe", "-e", Yjit::ABSENT]], builder.ran
  end

  # A stand-in for Ruby's YJIT, which the Ruby that runs this test may
  # lack: on or off as it starts, on once enabled unless +stuck+, with
  # +compiled+ methods compiled.
  def stand_in(on:, compiled: 1, stuck: false)
    <<~RUBY
      class RubyVM
        remove_const(:YJIT) if const_defined?(:YJIT)
        module YJIT
          @on = #{on}
          def self.enabled? = @on
          def self.enable = @on = #{!stuck}
          def self.runtime_stats = { compiled_iseq_count: #{compiled} }
        end
      end
    RUBY
  end

  # What Ruby says when it runs +script+ after +before+, or nil when the
  # script finds no fault.
  def fault(before, script)
    out, status = Open3.capture2e(RbConfig.ruby, "-e", before, "-e", script)
    out unless status.success?
  end

  def test_the_scripts_pass_only_where_yjit_starts_off_turns_on_and_compiles
    assert_nil fault(stand_in(on: false), Yjit::ENABLING)
    assert_nil fault(stand_in(on: true), Yjit::ENABLED)

    assert_includes fault(stand_in(on: true), Yjit::ENABLING), "YJIT is on before the program turns it on"
    assert_includes fault(stand_in(on: false, stuck: true), Yjit::ENABLING), "YJIT is off"
    assert_includes fault(stand_in(on: false), Yjit::ENABLED), "YJIT is off"
    assert_includes fault(stand_in(on: true, compiled: 0), Yjit::ENABLED), "YJIT compiled nothing"
  end

  def test_the_script_of_a_ruby_without_yjit_fails_one_that_holds_it
    without = "class RubyVM; remove_const(:YJIT) if const_defined?(:YJIT); end"

    assert_nil fault(without, Yjit::ABSENT)
    assert_includes fault(stand_in(on: false), Yjit::ABSENT), "this ruby holds YJIT"
  end
end
