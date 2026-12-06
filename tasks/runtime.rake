# frozen_string_literal: true

# Runtimes take minutes to build and download a hundred megabytes, so
# rake runtime stays out of the gate; CI runs it on each platform's own
# runner, and the Windows one on Linux (ci.yml), and
# test/integration/built_app_test.rb runs what it builds. With a PLATFORM, it builds
# that platform's runtime, which works for Windows from macOS or Linux.
desc "Build this computer's runtime, or PLATFORM's, into tmp/runtime (runtime/sources.yml pins its inputs)"
task :runtime, [:platform] do |_task, arguments|
  require_relative "runtime_builder"
  platform = arguments[:platform] ? RuntimeBuilder.platform(arguments[:platform]) : Fledge::Platform.local
  RuntimeBuilder.new(platform:).call
end

namespace :runtime do
  # The proof before the push of a runtime change (tasks/runtime_proof.rb),
  # which bin/check --runtime runs after the fast check.
  desc "Prove a runtime change before its push: build this computer's runtime, or PLATFORM's (android), and run CI's checks of apps built from it, for the files changed since BASE (default: the fast check's)"
  task :prove, [:platform, :base] do |_task, arguments|
    require_relative "runtime_proof"
    require_relative "fast_check"
    # A GitHub Actions job (runtime-proof.yml) proves a commit after its
    # push, where every check runs, whatever the commit touches.
    changed = FastCheck.new(root: File.expand_path("..", __dir__), base: arguments[:base]).changed unless ENV["GITHUB_ACTIONS"] == "true"
    RuntimeProof.new(**{ platform: arguments[:platform] }.compact, changed:).call
  rescue RuntimeProof::Failed => e
    abort "❌ #{e.message}"
  end

  # The pin commit of a release: with the release commit pushed and its CI
  # green, this downloads the runtimes
  # that CI run built (by default HEAD's newest run of ci.yml, on a push
  # or a dispatch, in which every job passed, the run release.yml
  # publishes from,
  # CIRuns#green) with the GitHub CLI and pins their SHA-256s in
  # lib/fledge/SHA256SUMS, for a commit of their own that is then tagged.
  desc "Pin the runtimes CI run RUN built (default: HEAD's) in lib/fledge/SHA256SUMS, before tagging a release"
  task :pin, [:run] do |_task, arguments|
    require_relative "runtime_pins"
    require_relative "ci_runs"
    head = `git rev-parse HEAD`.strip
    run = arguments[:run] || begin
      repository = `gh repo view --json nameWithOwner --jq .nameWithOwner`.strip
      CIRuns.new(repository:, token: `gh auth token`.strip).green(head, skipped: false).to_s
    rescue CIRuns::Error => e
      abort "❌ #{e.message}"
    end

    work = File.join("tmp", "pins")
    FileUtils.rm_rf(work)
    sh "gh", "run", "download", run, "--pattern", "runtime-*", "--dir", work
    puts "Pinned run #{run}'s runtimes in #{RuntimePins.write(work)}"
  end
end
