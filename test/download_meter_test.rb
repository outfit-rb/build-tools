# frozen_string_literal: true

require "stringio"
require_relative "test_helper"
require "outfit/download"

# What Outfit::Download::Meter says about a download's progress, and when
# it gives up on one that has stalled.
class DownloadMeterTest < Minitest::Test
  URL = "http://example.test/dist/ruby.tar.gz"

  def pace(bytes: 1_000, seconds: 30, report: 15)
    Outfit::Download::Pace.new(bytes:, seconds:, report:)
  end

  def meter(pace: pace(), total: 2_000_000, log: nil)
    Outfit::Download::Meter.new(URL, pace, total, log)
  end

  def test_a_download_that_keeps_to_the_pace_is_let_be
    meter = meter(pace: pace(bytes: 1, seconds: 0.05))
    sleep 0.06

    meter.add(10)
    sleep 0.06
    meter.add(10)
  end

  def test_a_download_that_falls_below_the_pace_for_the_whole_window_stalls
    meter = meter(pace: pace(bytes: 1_000_000, seconds: 0.05))
    sleep 0.06
    error = assert_raises(Outfit::Download::Stalled) { meter.add(10) }

    assert_equal "could not download #{URL}: less than 1000000 bytes a second for 0.05 seconds", error.message
  end

  def test_a_stalled_download_is_unreachable_and_so_is_tried_again
    assert_operator Outfit::Download::Stalled, :<, Outfit::Download::Unreachable
  end

  def test_a_download_that_has_not_run_a_whole_window_is_never_judged
    meter = meter(pace: pace(bytes: 1_000_000_000_000, seconds: 3_600))

    meter.add(1)
  end

  def test_a_download_says_how_far_it_has_got_each_time_the_report_pace_has_passed
    log = StringIO.new
    meter = meter(pace: pace(report: 0.05), log:)
    sleep 0.06
    meter.add(1_000_000)

    assert_match(%r{\Aruby\.tar\.gz: 1\.0 MB of 2\.0 MB \(50%\), \d+\.\d MB/s\n\z}, log.string)
  end

  def test_a_download_says_nothing_before_the_report_pace_has_passed
    log = StringIO.new
    meter(pace: pace(report: 3_600), log:).add(1_000_000)

    assert_empty log.string
  end

  def test_a_download_of_unknown_length_says_only_what_it_has_got
    log = StringIO.new
    meter = meter(pace: pace(report: 0.05), total: nil, log:)
    sleep 0.06
    meter.add(500_000)

    assert_match(%r{\Aruby\.tar\.gz: 0\.5 MB, \d+\.\d MB/s\n\z}, log.string)
  end

  def test_a_download_whose_length_is_zero_says_only_what_it_has_got
    log = StringIO.new
    meter = meter(pace: pace(report: 0.05), total: 0, log:)
    sleep 0.06
    meter.add(500_000)

    assert_match(%r{\Aruby\.tar\.gz: 0\.5 MB, \d+\.\d MB/s\n\z}, log.string)
  end

  def test_a_download_with_no_log_says_nothing
    meter = meter(pace: pace(report: 0.0))

    meter.add(1_000_000)
  end
end
