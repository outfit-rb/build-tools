# frozen_string_literal: true

class LicenseAudit
  # Raised by RubyBuilder when a runtime it built breaks the policy,
  # naming every violation, so that no such runtime is archived.
  class Failure < StandardError
    attr_reader :problems

    def initialize(platform, problems)
      @problems = problems
      super("the #{platform} runtime breaks Fledge's license policy (inputs/licenses.yml):\n#{problems.map { |problem| "  #{problem}" }.join("\n")}")
    end
  end
end
