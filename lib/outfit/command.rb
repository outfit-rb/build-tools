# frozen_string_literal: true

require "open3"
require_relative "error"

module Outfit
  module Command
    def self.run(*command, install:, env: {}, chdir: nil, input: nil)
      stdin_data = input ? File.binread(input) : ""
      output, status = chdir ? Open3.capture2e(env, *command, stdin_data:, chdir:) : Open3.capture2e(env, *command, stdin_data:)
      return output if status.success?

      raise Error, "#{File.basename(command.first.to_s)} failed (#{status}):\n#{text(output)}"
    rescue SystemCallError => e
      raise missing(command, e, install:)
    end

    def self.read(*command, install:, chdir: Dir.pwd, input: nil)
      output, error, status = Open3.capture3(*command, binmode: true, chdir:, stdin_data: input ? File.binread(input) : "")
      return output if status.success?

      raise Error, "#{File.basename(command.first.to_s)} failed (#{status}):\n#{text(error)}"
    rescue SystemCallError => e
      raise missing(command, e, install:)
    end

    def self.missing(command, error, install: nil)
      Error.new(["Could not run #{File.basename(command.first.to_s)} (#{error.message}).", install].compact.join(" "))
    end

    private_class_method def self.text(output)
      output.dup.force_encoding(Encoding::UTF_8).scrub.strip
    end
  end
end
