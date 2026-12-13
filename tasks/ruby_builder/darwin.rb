# frozen_string_literal: true

require "fileutils"
require_relative "unix"

class RubyBuilder
  # macOS: the Ruby RubyArchive builds, whose libruby and extensions name
  # libruby by its @rpath, signed ad hoc, since Apple Silicon runs only
  # signed code.
  class Darwin < Unix
    def finish(_stage); end

    # The opt-in ruby holds GMP where the license map lists it for that
    # ruby (Gmp.held?), and is otherwise the default ruby's files.
    def opt_in_holds_more?
      Gmp.held?(@builder.platform.name, opt_in: true)
    end

    def hardening_kind
      :darwin
    end
  end
end
