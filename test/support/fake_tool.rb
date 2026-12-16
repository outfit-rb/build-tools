# frozen_string_literal: true

require "json"

# What a FakeTools program runs: records the program's name, arguments,
# folder, and UV_PROJECT_ENVIRONMENT (null when unset) as a line of JSON in
# the file that FAKE_TOOLS_LOG gives, and ends with the status it was made
# with. ARGV is that name, that status, and the arguments.
name, status, *arguments = ARGV
File.open(ENV.fetch("FAKE_TOOLS_LOG"), "a") do |log|
  log.flock(File::LOCK_EX)
  log.puts(JSON.generate([name, arguments, Dir.pwd, ENV.fetch("UV_PROJECT_ENVIRONMENT", nil)]))
end
exit Integer(status)
