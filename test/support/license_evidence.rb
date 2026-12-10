# frozen_string_literal: true

require "yaml"
require_relative "../../tasks/license_audit"

# The evidence runtime/licenses.yml gives a component: the string the
# license audit looks for in each file the component is compiled into.
# A test that writes such a file writes this string into it, so that the
# test follows the entry when a pin's move rewrites it, as the move of
# Rust rewrites the commit its standard library's paths name.
module LicenseEvidence
  def self.of(id)
    YAML.safe_load_file(LicenseAudit::MAP).fetch("components").find { |entry| entry.fetch("id") == id }
      .fetch("embedded").first.fetch("evidence")
  end
end
