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

  # What a step's condition holds when no step runs in a run whose caller
  # sets rubies.yml's proven: the input itself, or something that only a
  # run that builds has, since every job is then on Linux and the build,
  # the check, and the key of the downloads are skipped.
  ONLY_IN_A_BUILD = [
    "!inputs.proven",
    "steps.build.outcome == ",
    "steps.check.outcome == ",
    "steps.downloads-key.outputs.files != ''",
    "runner.os == 'Windows'",
    "runner.os == 'macOS'",
  ].freeze

  # The steps of the jobs of `workflow` that would run in a run whose
  # rubies are proven, but for the one that says so.
  def self.running_when_proven(workflow)
    workflow.fetch("jobs").flat_map do |job_name, job|
      steps = job.fetch("steps").reject do |step|
        condition = step.fetch("if", "").to_s
        condition == "inputs.proven" || ONLY_IN_A_BUILD.any? { |part| condition.include?(part) }
      end
      steps.map { |step| "#{job_name}: #{step['name'] || step.fetch('uses')}" }
    end
  end

  def test_a_step_that_would_run_when_the_rubies_are_proven_is_found
    workflow = YAML.safe_load(<<~YAML)
      jobs:
        build:
          steps:
            - if: inputs.proven
              run: echo
            - if: ${{ !inputs.proven && inputs.source != '' }}
              run: echo
            - name: Check
              if: inputs.source != ''
              run: echo
            - uses: actions/checkout@v7
    YAML

    assert_equal ["build: Check", "build: actions/checkout@v7"], self.class.running_when_proven(workflow)
  end

  def test_rubies_yml_runs_no_step_and_asks_for_no_runner_but_linux_when_the_rubies_are_proven
    rubies = YAML.safe_load_file(File.join(ROOT, ".github", "workflows", "rubies.yml"))

    assert_empty self.class.running_when_proven(rubies)
    assert_equal({ "build" => "${{ inputs.proven && 'ubuntu-24.04' || matrix.os }}", "release-files" => "ubuntu-24.04" },
      rubies.fetch("jobs").transform_values { |job| job.fetch("runs-on") })
  end

  # Cutter's check of the run's jobs finds a job that is still running
  # when the release job starts before it ends, and releases nothing.
  def test_the_release_of_ci_yml_waits_for_every_other_job
    jobs = YAML.safe_load_file(File.join(ROOT, ".github", "workflows", "ci.yml")).fetch("jobs")

    assert_equal jobs.keys - ["release"], jobs.dig("release", "needs")
  end

  # A tag that the GitHub App pushes starts the workflows of its push,
  # and only a person's v1.0.0 has a release left to make. YAML 1.1 reads
  # a workflow's `on` as the key true.
  def test_ci_yml_runs_for_no_tag_that_cutter_makes
    ci = YAML.safe_load_file(File.join(ROOT, ".github", "workflows", "ci.yml"))

    assert_equal ["v1.0.0"], ci.dig(true, "push", "tags")
  end

  def test_every_workflow_that_checks_this_repository_out_checks_out_its_submodules_too
    problems = Dir.glob(File.join(ROOT, ".github", "workflows", "*.yml")).flat_map do |path|
      self.class.without_submodules(YAML.safe_load_file(path)).map { |step| "#{File.basename(path)} #{step}" }
    end

    assert_empty problems, "these checkouts of #{THIS_REPOSITORY} leave out the patches submodule, which tasks/license_audit.rb loads"
  end
end
