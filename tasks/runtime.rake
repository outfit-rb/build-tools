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
end
