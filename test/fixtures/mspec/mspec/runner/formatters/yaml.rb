# frozen_string_literal: true

# Stands in for MSpec's YAML formatter, whose finish writes the results.
class YamlFormatter
  def finish = print("---\n")
end
