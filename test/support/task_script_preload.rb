# frozen_string_literal: true

# Loaded by TaskScript (ruby -r) before a task runs as a script.
#
# The gems the tests run under are set up first, as the bundle exec that
# started the tests does by RUBYOPT, after the options of this command.
# Bundler then puts the folder of the gems' programs ahead of PATH, so
# the process takes the PATH the test gave it (TaskScript::PATH) back.
#
# In a process that a run of the tests which measures coverage started,
# SimpleCov starts too, and gives its result the name of that task. It leaves the
# merging of every process's results, the report, and the floors to the
# run, and prints nothing the task's caller would read.
require "bundler/setup"
ENV["PATH"] = ENV.fetch("OUTFIT_TASK_SCRIPT_PATH") if ENV.key?("OUTFIT_TASK_SCRIPT_PATH")

if ENV.key?("OUTFIT_TASK_SCRIPT_RESULT")
  root = File.expand_path("../..", __dir__)
  Dir.chdir(root) { require "simplecov" }
  SimpleCov.root(root)
  SimpleCov.command_name(ENV.fetch("OUTFIT_TASK_SCRIPT_RESULT"))
  SimpleCov.finalize_merge(false)
  SimpleCov.print_errors(false)
  SimpleCov.start

  # A process that starts another in its place ends with no at_exit, so it
  # hands in its result first.
  Object.prepend(Module.new do
    private def exec(...)
      SimpleCov.result
      super
    end
  end)
end
