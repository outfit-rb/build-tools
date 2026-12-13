# frozen_string_literal: true

require "rake"

# A rake file of tasks/ loaded into a Rake::Application that holds no other
# task, so that a test runs a task without the tasks of this run. A file loads once
# in a process: loading it again would start the coverage of its lines over.
module RakeFile
  ROOT = File.expand_path("../..", __dir__)

  # The application that holds the tasks of tasks/+name+.
  def self.application(name)
    @applications ||= {}
    @applications[name] ||= Rake::Application.new.tap do |application|
      within(application) { Kernel.load(File.join(ROOT, "tasks", name)) }
    end
  end

  # Runs the block with +application+ as Rake's, as the tasks it holds
  # look their prerequisites up there.
  def self.within(application)
    previous = Rake.application
    Rake.application = application
    yield
  ensure
    Rake.application = previous
  end
end
