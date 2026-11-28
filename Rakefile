# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "bundler/gem_tasks"

require "rdoc/task"
require_relative "tasks/lint_files"
RDoc::Task.new do |rdoc|
  rdoc.rdoc_dir = ENV["RDOC_OUTPUT"] || "tmp/rdoc"
  rdoc.main = "README.rdoc"
  # The files git tracks, so that the gems a build unpacks under an
  # example's vendor/cache are no part of Fledge's coverage.
  rdoc.rdoc_files.include(*LintFiles.documented(__dir__))
end

# Import all tasks from the tasks/ directory
Dir.glob("tasks/*.rake").each { |r| import r }

task default: %w[lint:fix test:all lint steep package:check]
