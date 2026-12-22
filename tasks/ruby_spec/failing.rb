# frozen_string_literal: true

require "yaml"

module RubySpec
  # The examples of ruby/spec that a platform's ruby may fail or skip,
  # from its list in failing/. A list is YAML, so that a program that isn't the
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
  # under the fact that reason rests on. A fact with `varies: true` makes
  # its examples fail or skip on some computers or in some runs only.
  module Failing
    # Where the lists are, from the repository's root and on the disk.
    PATH = "tasks/ruby_spec/failing"
    FOLDER = File.join(__dir__, "failing")

    # The list of each platform that has one. Every other platform's ruby
    # has to pass every example.
    LISTS = {
      "x86_64-linux" => "linux",
      "aarch64-linux" => "linux",
      "x86_64-linux-musl" => "linux-musl",
      "aarch64-linux-musl" => "linux-musl",
      "arm64-darwin" => "macos",
      "x64-mingw-ucrt" => "windows",
      "aarch64-mingw-ucrt" => "windows",
      "ios" => "ios",
      "android" => "android",
    }.freeze

    # Why an example is listed: its own reason and the fact that rests
    # on, and whether it +varies+, so that a run in which it passes
    # says nothing against the list.
    Entry = Data.define(:reason, :varies)

    # The Entry of each example listed for +platform+, by example.
    def self.on(platform)
      facts(platform).flat_map do |fact|
        fact.fetch("examples").map { |example, reason| [example, Entry.new(reason: "#{reason} #{fact.fetch('because')}", varies: fact.fetch("varies", false))] }
      end.to_h
    end

    # What the list of +platform+ holds, as its file does: the facts, each
    # with its examples.
    def self.facts(platform)
      list = LISTS[platform]
      list ? YAML.safe_load_file(File.join(FOLDER, "#{list}.yml")) : []
    end
  end
end
