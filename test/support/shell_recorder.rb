# frozen_string_literal: true

# Stands in for RubySpec::Phone::Shell in the tests of a phone's device:
# records each command, answers each captured one from +answers+, whose
# keys are the first words of a command and whose values are its output,
# a block that gives it, :fail for a command that fails, or an Exits for
# one that exits with its status (a failure unless the command accepts
# it), and calls +on_start+ with each command it starts. No process
# starts.
class ShellRecorder
  # The answer of a command that exits with +status+.
  Exits = Data.define(:status)

  attr_reader :commands, :environments

  def initialize(answers = {}, finishes: true, on_start: -> (_command) {})
    @answers = answers
    @finishes = finishes
    @on_start = on_start
    @commands = []
    @environments = []
  end

  def run(*command, env: {}, chdir: nil, accepting: [])
    @commands << command
    @environments << env
    _ = chdir
    exited = answer(command) if @answers.key?(prefix(command))
    return unless exited.is_a?(Exits) && !accepting.include?(exited.status)

    raise RubySpec::Phone::Shell::Failure, "#{command.join(' ')} failed (exit #{exited.status})"
  end

  def capture(*command, env: {})
    @commands << command
    @environments << env
    answer(command).to_s
  end

  def start(*command, env: {}, out: nil)
    @commands << command
    @environments << env
    _ = out
    @on_start.call(command)
    7
  end

  def finish(pid, seconds)
    @commands << [:finish, pid, seconds]
    @finishes
  end

  def wait(pid, seconds)
    @commands << [:wait, pid, seconds]
    @finishes
  end

  def stop(pid)
    @commands << [:stop, pid]
  end

  # Whether a command began with +words+.
  def ran?(*words)
    @commands.any? { |command| command.first(words.size) == words }
  end

  private def prefix(command)
    @answers.keys.select { |key| command.first(key.size) == key }.max_by(&:size)
  end

  private def answer(command)
    key = prefix(command)
    value = key ? @answers.fetch(key) : ""
    raise RubySpec::Phone::Shell::Failure, "#{command.join(' ')} failed" if value == :fail

    value.respond_to?(:call) ? value.call(command) : value
  end
end
