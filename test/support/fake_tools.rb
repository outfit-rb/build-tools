# frozen_string_literal: true

require "json"
require "rbconfig"
require "tmpdir"
require_relative "../../tasks/lint_files"

# Programs that record how they were called, in a folder a test puts on
# the PATH of a task it starts, so that no tool a task runs (a linter,
# the bundle) starts, whichever system the test runs on.
class FakeTools
  PROGRAM = File.expand_path("fake_tool.rb", __dir__)

  attr_reader :folder

  # A folder holding a program for each of +names+, which ends with the
  # status that +statuses+ has for its name, or with 0.
  def initialize(*names, statuses: {})
    @folder = Dir.mktmpdir("fake-tools")
    @log = File.join(@folder, "calls.jsonl")
    names.each { |name| write(name, statuses.fetch(name, 0)) }
  end

  # The environment that has a task start these programs first on PATH
  # and record their calls.
  def env
    { "PATH" => [@folder, ENV.fetch("PATH", "")].join(File::PATH_SEPARATOR), "FAKE_TOOLS_LOG" => @log }
  end

  # The path of the program +name+, as a command a task can be told to run.
  def path(name)
    File.join(@folder, Gem.win_platform? ? "#{name}.cmd" : name)
  end

  # Puts a program in the folder that starts the real +name+, which
  # the computer has, so that a PATH of this folder alone still gives a
  # task git, and not the other programs that git's own folder holds
  # (on a CI runner, /usr/bin holds shellcheck).
  def pass_through(name)
    real = LintFiles.which(name)
    if Gem.win_platform?
      File.binwrite(path(name), "@\"#{real}\" %*\r\n")
    else
      File.write(path(name), "#!/bin/sh\nexec '#{real}' \"$@\"\n")
      File.chmod(0o755, path(name))
    end
    self
  end

  # The path of the program +name+ as a task finds it on PATH, which on
  # Windows has the extension PATHEXT gives, in the case it gives it.
  def which(name)
    LintFiles.which(name, ENV.to_h.merge(env))
  end

  # Each call so far: the program's name, its arguments, and the folder
  # it ran in. Bundler puts the folder of the gems' programs ahead of
  # PATH, so where the gems are in the checkout, a task that starts
  # `bundle` starts the bundle's `bundle`, a script that has `ruby` run it;
  # that call counts as one of `bundle`.
  def calls
    return [] unless File.exist?(@log)

    File.readlines(@log).map do |line|
      name, arguments, folder, = JSON.parse(line)
      bundle = name == "ruby" && arguments.first.to_s.match?(%r{[/\\]bundle(?:\.\w+)?\z})
      bundle ? ["bundle", arguments.drop(1), folder] : [name, arguments, folder]
    end
  end

  # The UV_PROJECT_ENVIRONMENT each call of the program +name+ had, nil
  # for a call that had none.
  def project_environments(name)
    return [] unless File.exist?(@log)

    File.readlines(@log).map { |line| JSON.parse(line) }.select { |call| call.first == name }.map { |call| call[3] }
  end

  # The calls as the words the command line had, such as "shellcheck bin/x".
  def commands
    calls.map { |name, arguments, _folder| [name, *arguments].join(" ") }
  end

  def remove
    FileUtils.rm_rf(@folder)
  end

  private def write(name, status)
    ruby = RbConfig.ruby
    if Gem.win_platform?
      File.binwrite(path(name), "@\"#{ruby}\" \"#{PROGRAM}\" #{name} #{status} %*\r\n")
    else
      File.write(path(name), "#!/bin/sh\nexec '#{ruby}' '#{PROGRAM}' #{name} #{status} \"$@\"\n")
      File.chmod(0o755, path(name))
    end
  end
end
