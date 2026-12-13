# frozen_string_literal: true

# Loaded by TaskScript (ruby -r) before a task runs as a script, in a
# process that a run of the tests which measures coverage started. The
# process names its result for that task. It leaves the merging of every
# process's results, the report, and the floors to the run, and prints
# nothing the task's caller would read.
#
# The gems the tests run under are set up first, as the bundle exec that
# started the tests does by RUBYOPT, after the options of this command.
root = File.expand_path("../..", __dir__)
require "bundler/setup"
Dir.chdir(root) { require "simplecov" }
SimpleCov.root(root)
SimpleCov.command_name(ENV.fetch("OUTFIT_TASK_SCRIPT_RESULT"))
SimpleCov.finalize_merge(false)
SimpleCov.print_errors(false)
SimpleCov.start
