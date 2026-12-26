# frozen_string_literal: true

require_relative "../../tasks/ruby_builder"

# An iOS ruby that holds the slices a test names, whatever this
# repository's license map lists.
module IosSlices
  IOS = %w[ios-arm64 ios-arm64-simulator].freeze
  VISIONOS = %w[xros-arm64 xros-arm64-simulator].freeze

  # What a license map that lists +slices+ says of the iOS ruby.
  def self.map(*slices)
    { "platforms" => { "ios" => { "prefixes" => slices.map { |slice| "OutfittedRuby.xcframework/#{slice}/" } } } }
  end

  # The iOS ruby that such a map gives.
  def self.ruby(*slices)
    RubyBuilder::Mobile::PLATFORMS.fetch("ios").held(map: map(*slices))
  end
end
