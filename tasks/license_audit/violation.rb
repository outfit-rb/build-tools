# frozen_string_literal: true

class LicenseAudit
  # One way the tree breaks the policy.
  class Violation < Data.define(:rule, :path, :message)
    def to_s
      "#{rule}: #{path.empty? ? '' : "#{path}: "}#{message}"
    end
  end
end
