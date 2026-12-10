# frozen_string_literal: true

require "rdoc/task"
require_relative "tasks/lint_files"
RDoc::Task.new do |rdoc|
  rdoc.rdoc_dir = ENV["RDOC_OUTPUT"] || "tmp/rdoc"
  # The files git tracks, so that what a build leaves in the working copy
  # is no part of the coverage.
  rdoc.rdoc_files.include(*LintFiles.documented(__dir__))
end

# Import all tasks from the tasks/ directory
Dir.glob("tasks/*.rake").each { |r| import r }

task default: %w[lint:fix test:all lint steep]
