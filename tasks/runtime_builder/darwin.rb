# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "fileutils"
require_relative "unix"

class RuntimeBuilder
  # macOS: the Ruby RubyArchive builds, whose libruby and extensions name
  # libruby by its @rpath, signed ad hoc, since Apple Silicon runs only
  # signed code.
  class Darwin < Unix
    def finish(_stage); end

    def hardening_kind
      :darwin
    end
  end
end
