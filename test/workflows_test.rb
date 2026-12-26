# frozen_string_literal: true

require "json"
require "yaml"
require_relative "test_helper"
require_relative "../tasks/release_name"

# This repository's workflows. tasks/license_audit.rb loads
# outfit-rb/patches' series (patches/lib/series.rb), so any run of this
# repository's code that starts from a checkout without the `patches`
# submodule dies with a LoadError. A mistake in when a workflow runs, or
# in what waits for it, shows only as a run or a release that never
# comes, so the tests read those settings.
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
    assert_equal({ "build" => "${{ inputs.proven && 'ubuntu-24.04' || matrix.ruby.os }}", "release-files" => "ubuntu-24.04" },
      rubies.fetch("jobs").transform_values { |job| job.fetch("runs-on") })
  end

  # A move of a caller's pin of this repository gives it no ruby that it
  # didn't ask for, so nothing but the caller's own word starts a job for
  # one, and the files' check hears the same word.
  def test_rubies_yml_builds_a_platform_that_has_to_be_asked_for_only_when_asked
    rubies = self.class.load("rubies.yml")
    matrix = rubies.dig("jobs", "build", "strategy", "matrix")
    unasked = JSON.parse(matrix.fetch("exclude")[/\|\| '(.+)'\)/, 1])
    built = matrix.fetch("ruby").map { |ruby| ruby.fetch("platform") }

    assert_equal ReleaseName::ASKED_FOR, unasked.map { |entry| entry.dig("ruby", "platform") }
    assert_equal ReleaseName::PLATFORMS.keys.sort, built.sort
    ReleaseName::ASKED_FOR.each do |platform|
      input = self.class.triggers(rubies).dig("workflow_call", "inputs", platform)

      assert_equal ["boolean", false], input.values_at("type", "default")
      assert_includes matrix.fetch("exclude"), "inputs.#{platform} && '[]'"
      assert_includes rubies.dig("jobs", "release-files").to_s, "inputs.#{platform} && '--with=#{platform}'"
    end
  end

  def self.load(name) = YAML.safe_load_file(File.join(ROOT, ".github", "workflows", name))

  # A workflow's `on`, which YAML 1.1 reads as the key true.
  def self.triggers(workflow) = workflow.fetch(true)

  # Cutter's check of the run's jobs finds a job that is still running
  # when the release job starts before it ends, and releases nothing. A
  # job that needs the release job starts after it.
  def test_the_release_of_ci_yml_waits_for_every_other_job
    jobs = self.class.load("ci.yml").fetch("jobs")
    before = jobs.reject { |name, job| name == "release" || Array(job["needs"]).include?("release") }

    assert_equal before.keys, jobs.dig("release", "needs")
  end

  # GitHub starts no workflow for the record commit's push, and Cutter
  # starts only ci.yml on it. The build cop judges a fast run alone only
  # against its parent's. A run that holds its release can still record an
  # earlier one, and without !cancelled() GitHub skips every job after one
  # that failed.
  def test_ci_yml_starts_the_fast_run_of_the_record_commit
    job = self.class.load("ci.yml").dig("jobs", "record")

    assert_equal ["release", "${{ !cancelled() && needs.release.outputs.record == 'true' }}"], job.values_at("needs", "if")
    assert_includes job.fetch("steps").map { |step| step["run"] }.join, "gh workflow run fast.yml"
  end

  def test_fast_yml_judges_the_pushes_ci_yml_does
    fast, ci = %w[fast.yml ci.yml].map { |name| self.class.triggers(self.class.load(name)) }

    assert_equal ci.dig("push", "branches"), fast.dig("push", "branches")
    assert fast.key?("workflow_dispatch")
  end

  def test_no_push_replaces_the_fast_run_of_another
    concurrency = self.class.load("fast.yml").fetch("concurrency")

    assert_includes concurrency.fetch("group"), "github.sha"
    refute concurrency.fetch("cancel-in-progress")
  end

  def test_a_rerun_and_a_started_run_wait_for_no_push
    %w[fast.yml ci.yml].each do |name|
      group = self.class.load(name).dig("concurrency", "group")

      assert_includes group, "github.event_name == 'workflow_dispatch' || github.run_attempt != '1'", name
      assert_includes group, "github.run_id, github.run_attempt", name
    end
  end

  # A tag that the GitHub App pushes starts the workflows of its push,
  # and only a person's v1.0.0 has a release left to make.
  def test_ci_yml_runs_for_no_tag_that_cutter_makes
    assert_equal ["v1.0.0"], self.class.triggers(self.class.load("ci.yml")).dig("push", "tags")
  end

  # Two events can start ruby-watch.yml at once, and each of the two runs
  # would find no run of the pin watch, and start one.
  def test_ruby_watch_yml_runs_one_watch_at_a_time
    concurrency = self.class.load("ruby-watch.yml").dig("jobs", "watch", "concurrency")

    assert_equal({ "group" => "outfit-ruby-watch-${{ inputs.pin-watch }}", "cancel-in-progress" => false }, concurrency)
  end

  def test_the_build_cop_follows_both_workflows_of_a_push
    build_cop = self.class.load("build-cop.yml")
    names = %w[ci.yml fast.yml].map { |name| self.class.load(name).fetch("name") }

    assert_equal names, self.class.triggers(build_cop).dig("workflow_run", "workflows")
    assert_equal "fast.yml", build_cop.dig("jobs", "build-cop", "with", "per-push-workflow")
  end

  def test_every_workflow_that_checks_this_repository_out_checks_out_its_submodules_too
    problems = Dir.glob(File.join(ROOT, ".github", "workflows", "*.yml")).flat_map do |path|
      self.class.without_submodules(YAML.safe_load_file(path)).map { |step| "#{File.basename(path)} #{step}" }
    end

    assert_empty problems, "these checkouts of #{THIS_REPOSITORY} leave out the patches submodule, which tasks/license_audit.rb loads"
  end
end
