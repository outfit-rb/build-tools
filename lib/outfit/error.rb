# frozen_string_literal: true

# The library Outfit's build tasks share: the platforms it builds rubies
# for, the tools it runs, the downloads it checks, the archives it
# writes, and what a ruby holds.
module Outfit
  # A problem you can fix: a platform Outfit builds no ruby for, a tool
  # that is not installed, a download that will not finish.
  #
  # A build fails for reasons that are yours to fix, and for bugs that
  # are Outfit's. Treating both alike either buries your mistake in a
  # backtrace or hides Outfit's bug behind a polite sentence.
  #
  # Outfit raises this error, with a message written for you, for the
  # first kind only; anything else is a bug and keeps its backtrace.
  #
  # Use it to tell a mistake from a bug when you call Outfit's code from
  # Ruby.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   begin
  #     Outfit::Platform.find("sparc-solaris")
  #   rescue Outfit::Error => error
  #     warn error.message
  #   end
  #--
  # SPDX-SnippetEnd
  #++
  class Error < StandardError
  end

  # A command line a task cannot make sense of: an unknown platform, or a
  # word it does not take.
  #
  # A mistake in how a task was called needs a different answer from a
  # build that failed: the person needs to see how to call it, and a
  # script needs to tell "you called me wrong" from "I tried and failed."
  #
  # Use it in a task for any mistake its usage would have prevented.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   raise Outfit::UsageError, "unrecognized option '--frobnicate'"
  #--
  # SPDX-SnippetEnd
  #++
  class UsageError < Error
    # The command whose arguments are wrong, or +nil+ for the command
    # that was run.
    attr_reader :command

    # Creates the error with +message+, about +command+, when a command
    # with commands of its own names one of them.
    def initialize(message = nil, command: nil)
      super(message)
      @command = command
    end
  end
end
