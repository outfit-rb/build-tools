# frozen_string_literal: true

require "uri"

module Outfit
  module Download
    class Meter # :nodoc:
      def initialize(url, pace, total, log)
        @url = url
        @pace = pace
        @total = total
        @log = log
        @name = File.basename(URI(url).path.to_s)
        @started = @window = @reported = now
        @bytes = @window_bytes = 0
      end

      def add(size)
        @bytes += size
        @window_bytes += size
        time = now
        check(time)
        report(time)
      end

      private def check(time)
        elapsed = time - @window
        return if elapsed < @pace.seconds
        if @window_bytes < @pace.bytes * elapsed
          raise Stalled, "could not download #{@url}: less than #{@pace.bytes} bytes a second for #{@pace.seconds} seconds"
        end

        @window = time
        @window_bytes = 0
      end

      private def report(time)
        log = @log
        return unless log && time - @reported >= @pace.report

        @reported = time
        log.puts "#{@name}: #{megabytes(@bytes)}#{of_total}, #{megabytes(@bytes / (time - @started))}/s"
      end

      private def of_total
        total = @total
        return "" unless total&.positive?

        " of #{megabytes(total)} (#{@bytes * 100 / total}%)"
      end

      private def megabytes(bytes)
        format("%.1f MB", bytes / 1_000_000.0)
      end

      private def now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
