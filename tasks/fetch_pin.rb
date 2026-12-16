# frozen_string_literal: true

#--
# SPDX-FileComment: Adapted from .github/scripts/fetch_pin.rb on Fledge's
#   spike/permissive branch (58edf27d27912d062ccfa5c4960533a220c9eb24).
#++

require_relative "ruby_builder"

# Downloads one input inputs/sources.yml pins, checked against its
# SHA-256, into the download cache (DownloadCache.folder), and prints
# where it is. When the pin's url fails, each of its mirrors is tried in
# order, checked against the same SHA-256. Aborts, printing nothing on
# standard output, when none serves the file, so a caller that assigns
# the path to a variable stops there. .github/scripts/fetch_pin.rb makes
# the call, with the keys it is given, such as ["ruby", "platforms",
# "x86_64-linux"] or ["replaceability", "musl"].
class FetchPin
  # The pin at +keys+ in +builder+'s sources, whose path goes to +out+
  # and whose download's progress goes to +err+.
  def initialize(keys, builder: RubyBuilder.new, out: $stdout, err: $stderr)
    @keys = keys
    @builder = builder
    @out = out
    @err = err
  end

  # Downloads the pin and prints its path, or aborts saying why it
  # couldn't.
  def call
    pin = @builder.sources.dig(*@keys) or abort "no pin at #{@keys.join(' ')} in inputs/sources.yml"
    @out.puts progress_to_standard_error { @builder.fetch_pin(pin) }
  rescue Outfit::Error => e
    abort "fetch_pin: #{e.message}"
  end

  # What the download says goes to standard error, so that the path is
  # all a caller reads from standard output.
  private def progress_to_standard_error
    stdout = $stdout
    $stdout = @err
    yield
  ensure
    $stdout = stdout
  end
end
