# frozen_string_literal: true

require_relative "test_helper"
require "stringio"
require_relative "../tasks/fetch_pin"

# Downloading a pin for a caller that reads the path from standard
# output: the path alone goes there, and a pin that can't be found or
# downloaded ends the call with a message on standard error.
class FetchPinTest < Minitest::Test
  PIN = { "url" => "https://example.test/musl.tar.gz", "sha256" => "a" * 64 }.freeze

  # A RubyBuilder's sources and download, with the path it answers, or
  # the error it raises, in place of a request to the network.
  class Builder
    attr_reader :sources, :fetched

    def initialize(sources, answer)
      @sources = sources
      @answer = answer
    end

    def fetch_pin(pin)
      @fetched = pin
      $stdout.puts "Downloading #{pin.fetch('url')}"
      raise @answer if @answer.is_a?(Exception)

      @answer
    end
  end

  def setup
    @out = StringIO.new
    @err = StringIO.new
  end

  def test_it_prints_the_path_and_sends_the_download_s_progress_to_standard_error
    builder = Builder.new({ "replaceability" => { "musl" => PIN } }, "/cache/aaa/musl.tar.gz")

    fetch(%w[replaceability musl], builder)

    assert_equal PIN, builder.fetched
    assert_equal "/cache/aaa/musl.tar.gz\n", @out.string
    assert_equal "Downloading https://example.test/musl.tar.gz\n", @err.string
  end

  def test_it_puts_standard_output_back_when_it_is_done
    stdout = $stdout
    fetch(%w[musl], Builder.new({ "musl" => PIN }, "/cache/musl.tar.gz"))

    assert_same stdout, $stdout
  end

  def test_it_finds_a_pin_by_each_key_in_turn
    builder = Builder.new({ "ruby" => { "platforms" => { "x86_64-linux" => PIN } } }, "/cache/ruby.tar.gz")

    fetch(%w[ruby platforms x86_64-linux], builder)

    assert_equal PIN, builder.fetched
  end

  def test_a_download_that_fails_ends_the_call_and_prints_no_path
    builder = Builder.new({ "musl" => PIN }, Outfit::Error.new("could not download musl.tar.gz"))
    stdout = $stdout

    error = assert_raises(SystemExit) { fetch(%w[musl], builder) }

    refute_predicate error, :success?
    assert_equal "fetch_pin: could not download musl.tar.gz", error.message
    assert_equal "", @out.string
    assert_same stdout, $stdout
  end

  def test_keys_that_lead_to_no_pin_end_the_call_before_any_download
    builder = Builder.new({ "musl" => PIN }, "/cache/musl.tar.gz")

    error = assert_raises(SystemExit) { fetch(%w[musl platforms none], builder) }

    assert_equal "no pin at musl platforms none in inputs/sources.yml", error.message
    assert_nil builder.fetched
    assert_equal "", @out.string
  end

  private def fetch(keys, builder)
    capture_io { FetchPin.new(keys, builder:, out: @out, err: @err).call }
  end
end
