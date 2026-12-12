# frozen_string_literal: true

# Rubies take minutes to build and download a hundred megabytes, so
# rake ruby stays out of the gate; the CI of each repository that calls
# rubies.yml builds each platform's on that platform's own runner, and
# test/integration/built_app_test.rb runs what it builds. With a PLATFORM, it builds
# that platform's ruby, which works for Windows from macOS or Linux,
# and with copyleft after it, that platform's copyleft ruby (ADR 108 in setdef/Fledge).
desc "Build this computer's ruby, or PLATFORM's (its copyleft ruby with copyleft), into tmp/ruby (inputs/sources.yml pins its inputs)"
task :ruby, [:platform, :copyleft] do |_task, arguments|
  require_relative "ruby_builder"
  platform = arguments[:platform] ? RubyBuilder.platform(arguments[:platform]) : Outfit::Platform.local
  RubyBuilder.new(platform:, copyleft: RubyBuilder.copyleft?(arguments[:copyleft])).call
end
