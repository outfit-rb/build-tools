# frozen_string_literal: true

require "yaml"
require_relative "../../tasks/ruby_builder"

# Stands in for the builder where a phone's recipe asks its computer's
# tools for something: keeps each command it runs, answers each captured
# command from +answers+, whose keys are the first words of a command and
# whose values are its output, or a block that gives it from the command,
# and calls +effect+ with each command it runs, so that a test can leave
# what the tool would. With +opt_in+, it builds the phone's opt-in ruby. A command no answer is for raises, so that a test
# names every tool its code asks.
class CommandRecorder
  attr_reader :ran, :captured, :platform, :sources, :host

  def initialize(platform, answers: {}, host: "arm64-darwin", opt_in: false, &effect)
    @platform = RubyBuilder.platform(platform)
    @host = Outfit::Platform.find(host)
    @sources = YAML.safe_load_file(File.join(RubyBuilder::ROOT, "inputs", "sources.yml"))
    @answers = answers
    @opt_in = opt_in
    @effect = effect
    @ran = []
    @captured = []
  end

  def opt_in? = @opt_in

  # The path a program this computer runs reads: the same.
  def path(file) = file

  # The download +url+ names, as the file name the download cache gives it.
  def fetch_pin(pin) = fetch(pin.fetch("url"), pin.fetch("sha256"))

  def fetch(url, _sha256)
    File.join("downloads", File.basename(url))
  end

  def run(*command, **)
    command.shift if command.first.is_a?(Hash)
    @ran << command
    @effect&.call(command)
  end

  def capture(*command)
    @captured << command
    key = @answers.keys.select { |words| command.first(words.size) == words }.max_by(&:size) or raise "asked #{command.inspect}"
    answer = @answers.fetch(key)
    (answer.respond_to?(:call) ? answer.call(command) : answer).to_s
  end

  # The commands that began with +words+.
  def ran?(*words)
    @ran.any? { |command| command.first(words.size) == words }
  end
end
