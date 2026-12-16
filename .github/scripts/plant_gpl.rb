# frozen_string_literal: true

# Slips two pieces of GPL code into an unpacked ruby, for CI to prove
# that the license audit still refuses them (license-checks.sh), and
# prints the extension's path within the tree (GplPlanter):
#
#   ruby .github/scripts/plant_gpl.rb PLATFORM TREE
require_relative "../../tasks/gpl_planter"

puts GplPlanter.new(ARGV).call
