# frozen_string_literal: true

# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT

require_relative "tasks/lint_files"

# The files git tracks, as every check of the gate reads (tasks/lint_files.rb).
target :lib do
  signature(*LintFiles.tracked(__dir__, "sig").grep(/\.rbs\z/))
  check(*LintFiles.tracked(__dir__, "lib").grep(/\.rb\z/))
  library "digest", "fileutils", "json", "net-http", "open3", "openssl", "pathname", "shellwords", "stringio", "tempfile", "tmpdir", "uri", "yaml", "zlib"
end
