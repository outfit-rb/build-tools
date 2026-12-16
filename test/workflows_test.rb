# frozen_string_literal: true

require "yaml"
require_relative "test_helper"

# The workflows that run this repository's code. tasks/license_audit.rb
# loads outfit-rb/patches' series (patches/lib/series.rb), so any run of
# this repository's code that starts from a checkout without the
# `patches` submodule dies with a LoadError.
class WorkflowsTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  THIS_REPOSITORY = "outfit-rb/build-tools"

  # The names of the steps of `workflow` that check this repository out
  # into the workspace's root, where its code runs, without its
  # submodules. A checkout with a `path` holds some other repository,
  # such as the caller's, and one of another `repository` holds that one.
  def self.without_submodules(workflow)
    workflow.fetch("jobs").flat_map do |job_name, job|
      steps = job.fetch("steps", []).select { |step| checks_out_here?(step) && step.dig("with", "submodules") != true }
      steps.map { |step| "#{job_name}: #{step.fetch('uses')}" }
    end
  end

  def self.checks_out_here?(step)
    return false unless step["uses"].to_s.start_with?("actions/checkout@")

    with = step.fetch("with", {})
    !with.key?("path") && [nil, THIS_REPOSITORY].include?(with["repository"])
  end

  def test_a_checkout_of_this_repository_without_its_submodules_is_found
    workflow = YAML.safe_load(<<~YAML)
      jobs:
        watch:
          steps:
            - uses: actions/checkout@v7
              with:
                repository: #{THIS_REPOSITORY}
            - uses: actions/checkout@v7
              with:
                repository: #{THIS_REPOSITORY}
                submodules: true
            - uses: actions/checkout@v7
              with:
                path: .caller
            - uses: actions/checkout@v7
              with:
                repository: someone/else
            - run: ruby tasks/license_audit.rb
    YAML

    assert_equal ["watch: actions/checkout@v7"], self.class.without_submodules(workflow)
  end

  def test_every_workflow_that_checks_this_repository_out_checks_out_its_submodules_too
    problems = Dir.glob(File.join(ROOT, ".github", "workflows", "*.yml")).flat_map do |path|
      self.class.without_submodules(YAML.safe_load_file(path)).map { |step| "#{File.basename(path)} #{step}" }
    end

    assert_empty problems, "these checkouts of #{THIS_REPOSITORY} leave out the patches submodule, which tasks/license_audit.rb loads"
  end
end
