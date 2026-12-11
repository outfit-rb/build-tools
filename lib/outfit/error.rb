# frozen_string_literal: true

module Outfit
  class Error < StandardError
  end

  class UsageError < Error
    attr_reader :command

    def initialize(message = nil, command: nil)
      super(message)
      @command = command
    end
  end
end
