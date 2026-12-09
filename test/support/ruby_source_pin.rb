# frozen_string_literal: true

require_relative "license_evidence"

# The revision of Ruby's source that runtime/licenses.yml's ruby entry
# gives: the license audit looks for it in the program or library of
# each Ruby that entry describes. A test that writes such a Ruby writes
# this revision into it, so that the test follows the pin.
module RubySourcePin
  def self.revision = LicenseEvidence.of("ruby")
end
