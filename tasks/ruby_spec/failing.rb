# frozen_string_literal: true

require "yaml"

module RubySpec
  # The examples of ruby/spec that a platform's ruby may fail, from its
  # list in failing/. A list is YAML, so that a program that isn't the
  # check, such as one that writes docs, can read it too:
  #
  #   - because: The fact of the platform that several examples run into.
  #     evidence:
  #       - https://example.test/where-the-fact-was-found
  #     examples:
  #       "core: Dir.scan handles character devices": What this example does that the fact makes fail.
  #
  # Each example is named as Result names one: ruby/spec's directory, and
  # MSpec's description. It is listed by itself, with a reason of its own,
  # under the fact that reason rests on.
  module Failing
    # Where the lists are, from the repository's root and on the disk.
    PATH = "tasks/ruby_spec/failing"
    FOLDER = File.join(__dir__, "failing")

    # The list of each platform that has one. Every other platform's ruby
    # has to pass every example.
    LISTS = { "x86_64-linux-musl" => "linux-musl", "aarch64-linux-musl" => "linux-musl", "android" => "android" }.freeze

    # The examples listed for +platform+, each with its reason: its own,
    # and the fact it rests on.
    def self.on(platform)
      facts(platform).flat_map { |fact| fact.fetch("examples").map { |example, reason| [example, "#{reason} #{fact.fetch('because')}"] } }.to_h
    end

    # What the list of +platform+ holds, as its file does: the facts, each
    # with its examples.
    def self.facts(platform)
      list = LISTS[platform]
      list ? YAML.safe_load_file(File.join(FOLDER, "#{list}.yml")) : []
    end
  end
end
