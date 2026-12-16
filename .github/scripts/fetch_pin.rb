# frozen_string_literal: true

# Downloads one input inputs/sources.yml pins into the download cache and
# prints where it is (FetchPin). Exits nonzero, printing nothing on
# standard output, when no pin is at the keys or none of its URLs serves
# the file.
#
#   ruby .github/scripts/fetch_pin.rb KEY...
#
# KEY... is the path to the pin in sources.yml, such as
# "ruby platforms x86_64-linux" or "replaceability musl".
require_relative "../../tasks/fetch_pin"

FetchPin.new(ARGV).call
