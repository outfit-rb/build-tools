# frozen_string_literal: true

require "yaml"

module RubySpec
  # Everything a platform's rubies may fail, skip, or lack, from the one
  # file that says so, exceptions.yml, whose comment gives its form. It
  # is YAML, so that a program that isn't the check, such as the one that
  # writes docs, can read it too, and only humans may edit it.
  #
  # An example is named as Result names one: ruby/spec's directory, and
  # MSpec's description. A reason with `varies: true` makes its examples
  # fail or skip on some computers or in some runs only.
  module Exceptions
    # Where the file is, from the repository's root and on the disk.
    PATH = "tasks/ruby_spec/exceptions.yml"
    FILE = File.join(__dir__, "exceptions.yml")

    # The file's name for each platform. A system's rubies for both of its
    # processors share a name.
    NAMES = {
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

    # Why something is listed: what it does, and the reason that rests on,
    # and whether it +varies+, so that a run in which an example passes
    # says nothing against the file.
    Entry = Data.define(:reason, :varies)

    # The Entry of each example that +platform+'s rubies may fail or skip,
    # by example, from +reasons+.
    def self.examples(platform, reasons = self.reasons)
      name = NAMES[platform]
      reasons.flat_map do |reason|
        listed = reason.fetch("exceptions").select { |group| group.fetch("platforms").include?(name) }.map { |group| group.fetch("examples", {}) }
        listed.reduce({}, :merge).map { |example, does| [example, Entry.new(reason: "#{does} #{reason.fetch('because')}", varies: reason.fetch("varies", false))] }
      end.to_h
    end

    # What the file holds: the reasons, each with its evidence and the
    # exceptions that rest on it.
    def self.reasons = YAML.safe_load_file(FILE)
  end
end
