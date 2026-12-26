# frozen_string_literal: true

require "yaml"

module RubySpec
  # Everything a platform's rubies may fail, skip, or lack, from the one
  # file that lists it, allowed.yml, whose comment gives its form, and
  # whose every change the maintainer OKs. Why a group of them is allowed is in the
  # group's alibi, which the check has no use for: the gate fails for a
  # group without one (rake lint:alibi).
  #
  # An example is named as Result names one: ruby/spec's directory, and
  # MSpec's description, and a method as MethodList names one, so no
  # example has a method's name. A ruby fails, skips, or lacks the
  # exceptions of a group with `varies: true` on some computers or in some
  # runs only.
  module Exceptions
    # Where the file is, from the repository's root and on the disk.
    PATH = "tasks/ruby_spec/allowed.yml"
    FILE = File.join(__dir__, "allowed.yml")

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
      "visionos" => "visionos",
      "android" => "android",
    }.freeze

    # What something that is listed +does+ that keeps it from passing, and
    # whether it +varies+, so that a run without it says nothing against
    # the file.
    Entry = Data.define(:does, :varies)

    # The Entry of each example that +platform+'s rubies may fail or skip,
    # and of each method that they may define and not implement, by name,
    # from +groups+.
    def self.on(platform, groups = self.groups)
      groups.each_value.flat_map do |group|
        listed = group.fetch("exceptions").select { |some| some.fetch("platforms").include?(NAMES[platform]) }
        listed.flat_map { |some| some.except("platforms").values.flat_map(&:to_a) }.map do |name, does|
          [name, Entry.new(does:, varies: group.fetch("varies", false))]
        end
      end.to_h
    end

    # What the file holds: each group of exceptions, by its name.
    def self.groups = YAML.safe_load_file(FILE)
  end
end
