# frozen_string_literal: true

require "digest"
require "fileutils"
require "open3"
require "rbconfig"

# Runs one of the tasks as callers do, `ruby tasks/NAME ARGUMENTS`, in a
# separate process, and answers what it wrote and how it ended. A run of
# the tests that measures coverage (.simplecov) has the process measure
# it too and add what it ran to the run's, so that the lines and branches
# a file runs only as a script count: a test that loaded the file again in
# the test's process would measure only that second load.
#
# A test that uses it spends most of its time waiting for the process,
# which takes from a quarter of a second to a few seconds to start Ruby,
# the bundle, and the task. Each class of such tests calls
# parallelize_me!, so that Minitest runs its tests on threads that wait
# together, after the tests that run one at a time. Each call gives its
# process its own environment and folder, and the processes share only
# the file of coverage results, which SimpleCov writes under a lock.
module TaskScript
  ROOT = File.expand_path("../..", __dir__)

  # Sets the process up, and starts SimpleCov in it when the run measures
  # coverage (task_script_preload.rb).
  PRELOAD = File.expand_path("task_script_preload.rb", __dir__)

  # The variable that gives the process the name of its result, when it
  # measures coverage.
  RESULT_NAME = "OUTFIT_TASK_SCRIPT_RESULT"

  # The variable that gives the process the PATH of the test.
  PATH = "OUTFIT_TASK_SCRIPT_PATH"

  # Runs the task +name+ (such as "pin_check.rb", in tasks, or +folder+) with +arguments+, +stdin+
  # as its standard input, and +env+ added to its environment, in the
  # folder +chdir+, and returns its output, its error output, and its
  # Process::Status.
  def self.run(name, *arguments, stdin: "", env: {}, chdir: ROOT, folder: "tasks")
    start(File.join(ROOT, folder, name), [], arguments, stdin:, env:, chdir:)
  end

  # Runs rake as a caller does, on the Rakefile +rakefile+ with +arguments+,
  # and returns what Rake wrote, and how it ended, as TaskScript.run does.
  def self.rake(*arguments, rakefile: File.join(ROOT, "Rakefile"), env: {}, chdir: ROOT)
    start(Gem.bin_path("rake", "rake"), ["-f", rakefile], arguments, env:, chdir:)
  end

  # Whether the run of the tests this is in measures coverage. A run that
  # does forgets the results an earlier run left, which would otherwise
  # merge into this one's until merge_timeout (.simplecov) has passed, as
  # this file loads: before any test starts a process, so that no
  # process's result is forgotten.
  MEASURING = defined?(Coverage) && Coverage.running?
  FileUtils.rm_f(File.join(SimpleCov.coverage_path, ".resultset.json")) if MEASURING

  def self.start(program, before, arguments, env:, chdir:, stdin: "")
    result = "#{File.basename(program)} #{Digest::SHA1.hexdigest([before, arguments, stdin, env, chdir].inspect)[0, 8]}"
    given = env.slice("PATH").transform_keys { PATH }
    given[RESULT_NAME] = result if MEASURING
    Open3.capture3(given.merge(env), RbConfig.ruby, "-r#{PRELOAD}", program, *before, *arguments, stdin_data: stdin, chdir:)
  end
  private_class_method :start
end
