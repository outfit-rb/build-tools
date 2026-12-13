# frozen_string_literal: true

require "digest"
require "open3"
require "rbconfig"

# Runs one of the tasks as callers do, `ruby tasks/NAME ARGUMENTS`, in a
# process of its own, and answers what it wrote and how it ended. A run of
# the tests that measures coverage (.simplecov) has the process measure
# it too and add what it ran to the run's, so that the lines and branches
# a file runs only as a script count: a test that loaded the file again in
# its own process would measure only that second load.
module TaskScript
  ROOT = File.expand_path("../..", __dir__)

  # Starts SimpleCov in the process, from the folder of .simplecov.
  MEASURING = File.expand_path("task_script_coverage.rb", __dir__)

  # The variable that gives the process the name of its result.
  RESULT_NAME = "OUTFIT_TASK_SCRIPT_RESULT"

  # Runs the task +name+ (such as "pin_check.rb") with +arguments+, +stdin+
  # as its standard input, and +env+ added to its environment, in the
  # folder +chdir+, and returns its output, its error output, and its
  # Process::Status.
  def self.run(name, *arguments, stdin: "", env: {}, chdir: ROOT)
    result = "#{name} #{Digest::SHA1.hexdigest([arguments, stdin, env, chdir].inspect)[0, 8]}"
    options = measuring? ? ["-r#{MEASURING}"] : []
    Open3.capture3({ RESULT_NAME => result }.merge(env), RbConfig.ruby, *options, File.join(ROOT, "tasks", name), *arguments, stdin_data: stdin, chdir:)
  end

  # Whether the run of the tests this is in measures coverage. When it
  # first does, it forgets the results an earlier run left, which would
  # otherwise merge into this one's for ten minutes.
  def self.measuring?
    return false unless defined?(Coverage) && Coverage.running?

    @forgotten ||= FileUtils.rm_f(File.join(SimpleCov.coverage_path, ".resultset.json")) || true
  end
end
