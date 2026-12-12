# frozen_string_literal: true

require "json"

# The coverage floors of one system (.simplecov): a floor for each file
# below 100% of its lines or branches, at what its tests covered.
# bin/check raises them once the unit tests pass (rake coverage:floors)
# and fails when one moves, so that the commit whose tests raised a floor
# records it, and no later commit can let the file fall back.
#
# SimpleCov::Baseline raises them, by the rules `simplecov ratchet`
# follows, here in the process that calls, since the command's code
# resets SimpleCov's settings when it reads them, which ends the report
# of a test run it is called in.
class CoverageFloors
  # Raised when the coverage or the floors can't be read.
  class Error < StandardError; end

  # Each criterion the floors hold, and its name in coverage.json's keys.
  CRITERIA = { line: "lines", branch: "branches" }.freeze

  # The floors in the YAML file +baseline+, raised from the coverage
  # SimpleCov's JSON formatter wrote to +coverage+.
  def initialize(baseline:, coverage:)
    @baseline = baseline
    @coverage = coverage
  end

  # Raises each floor to what the coverage records, and drops the floor
  # of a file it no longer counts. Returns the files whose floors moved,
  # or, when there were no floors, the baseline it wrote with a floor for
  # every file.
  def tighten
    require "simplecov"
    current = measured
    floors = read
    return write(SimpleCov::Baseline.generate(current), [@baseline]) unless floors

    outcome = floors.ratchet(current)
    moved = outcome.tightened + outcome.pruned
    moved.empty? ? moved : write(outcome.baseline, moved)
  end

  private def measured
    JSON.parse(File.read(@coverage)).fetch("coverage").transform_values do |file|
      CRITERIA.to_h do |criterion, name|
        [criterion, { percent: SimpleCov.round_coverage(file.fetch("#{name}_covered_percent")), missed: file.fetch("missed_#{name}") }]
      end
    end
  rescue SystemCallError, JSON::ParserError, KeyError => e
    raise Error, "#{@coverage} holds no coverage a whole run of the unit tests wrote: #{e.message}"
  end

  private def read
    SimpleCov::Baseline.read_if_exists(@baseline)
  rescue SimpleCov::ConfigurationError => e
    raise Error, e.message
  end

  # In binary mode, so that Windows writes the LF every checkout has.
  private def write(floors, moved)
    File.binwrite(@baseline, floors.to_yaml)
    moved
  end
end
