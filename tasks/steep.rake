# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

namespace :steep do
  desc "Run Steep type checker"
  task :check do
    sh "bundle exec steep check"
  end
end

namespace :rbs do
  desc "Validate the signatures in sig/ against RBS's core library"
  task :validate do
    libraries = %w[digest fileutils json net-http open3 openssl pathname shellwords stringio tempfile tmpdir uri yaml zlib].flat_map { |library| ["-r", library] }
    sh "bundle", "exec", "rbs", *libraries, "-I", "sig", "validate"
  end

  desc "Check every signature has an implementation and every public method a signature"
  task :parity do
    ruby File.expand_path("rbs_parity.rb", __dir__), *%w[--sig sig --lib lib]
  end
end

desc "Run Steep type checker"
task steep: %w[steep:check]

namespace :lint do
  desc "Run RBS linting (valid signatures, signature and implementation parity)"
  task rbs: %w[rbs:validate rbs:parity]
end
