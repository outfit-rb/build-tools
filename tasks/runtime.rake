# frozen_string_literal: true

# Runtimes take minutes to build and download a hundred megabytes, so
# rake runtime stays out of the gate; CI runs it on each platform's own
# runner, and the Windows one on Linux (ci.yml), and
# test/integration/built_app_test.rb runs what it builds. With a PLATFORM, it builds
# that platform's runtime, which works for Windows from macOS or Linux,
# and with copyleft after it, that platform's copyleft runtime (ADR 108).
desc "Build this computer's runtime, or PLATFORM's (its copyleft runtime with copyleft), into tmp/runtime (runtime/sources.yml pins its inputs)"
task :runtime, [:platform, :copyleft] do |_task, arguments|
  require_relative "runtime_builder"
  platform = arguments[:platform] ? RuntimeBuilder.platform(arguments[:platform]) : Fledge::Platform.local
  RuntimeBuilder.new(platform:, copyleft: RuntimeBuilder.copyleft?(arguments[:copyleft])).call
end

