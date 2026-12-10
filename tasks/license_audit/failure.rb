# frozen_string_literal: true

class LicenseAudit
  # Raised by RubyBuilder when a ruby it built breaks the policy,
  # naming every violation, so that no such ruby is archived.
  class Failure < StandardError
    attr_reader :problems

    def initialize(platform, problems)
      @problems = problems
      super("the #{platform} ruby breaks Outfit's license policy (inputs/licenses.yml):\n#{problems.map { |problem| "  #{problem}" }.join("\n")}")
    end
  end
end
