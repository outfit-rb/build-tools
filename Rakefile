# frozen_string_literal: true

require "rdoc/task"
require_relative "tasks/lint_files"
RDoc::Task.new do |rdoc|
  rdoc.rdoc_dir = ENV["RDOC_OUTPUT"] || "tmp/rdoc"
  # The files git tracks, so that the gems a build unpacks under an
  # example's vendor/cache are no part of Fledge's coverage.
  rdoc.rdoc_files.include(*LintFiles.documented(__dir__))
end

# Import all tasks from the tasks/ directory
Dir.glob("tasks/*.rake").each { |r| import r }

task default: %w[lint:fix test:all lint steep]
