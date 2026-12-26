# frozen_string_literal: true

require "rubycritic/rake_task"
require "inch/rake"
require_relative "lint_files"
require_relative "ruby_header"

# RuboCop reads the files git tracks, not what a build left in the
# working copy (LintFiles.ruby), and runs in this process so that the
# list of files is no limit on a command line.
desc "Run RuboCop on the files git tracks"
task :rubocop do
  require "rubocop"
  files = LintFiles.ruby(Dir.pwd)
  next if files.empty?

  RuboCop::CLI.new.run(["--force-exclusion", *files]).zero? or abort "❌ RuboCop found offenses"
end

# Run rubycritic in a shell to prevent it from exiting the rake process
task :rubycritic do
  sh "bundle", "exec", "rubycritic", "--no-browser", *LintFiles.rated(Dir.pwd)
end

Inch::Rake::Suggest.new("doc:suggest", "exe/**/*.rb", "lib/**/*.rb", "sig/**/*.rbs") do |suggest|
  suggest.args << ""
end

# The folder whose uv.lock pins the REUSE tool and everything it imports,
# each by the hashes of its wheels.
REUSE_PROJECT = File.expand_path("../.config/reuse", __dir__)

namespace :reuse do
  # --frozen takes uv.lock as it is, and checks each wheel against its
  # hash. --no-build refuses a source distribution, whose build would
  # fetch tools that nothing pins. The interpreter is the one on PATH,
  # which mise.toml pins, never one that uv downloads or has installed.
  # The environment goes in tmp/, which git ignores: reuse asks git for
  # the folders it ignores with ls-files --no-empty-directory, which
  # left out the .venv that uv makes in .config/reuse, and reuse lint
  # then read the packages in it.
  desc "Run the REUSE Tool to confirm REUSE compliance"
  task :lint do
    environment = { "UV_PROJECT_ENVIRONMENT" => File.join(Dir.pwd, "tmp", "reuse") }
    sh environment, "uv", "run", "--project", REUSE_PROJECT, "--frozen", "--no-build", "--no-python-downloads",
      "--python-preference", "only-system", "reuse", "lint"
  end

  desc "Normalize the SPDX headers Ruby files carry: frozen_string_literal first, SPDX in a #--/#++ block (tasks/ruby_header.rb)"
  task :normalize_ruby do
    fixed = RubyHeader.fix(".", RubyHeader.files("."))
    fixed.each { |file| puts "  Normalized #{file}" }
    puts fixed.empty? ? "All Ruby files properly normalized!" : "Fixed #{fixed.size} files."
  end
end
task(:reuse) { Rake::Task["reuse:lint"].invoke }

namespace :lint do
  # rdoc:coverage exits the process when anything is undocumented, so it
  # runs in a child process that can fail the gate without ending rake.
  task :safe_rdoc_coverage do
    sh "bundle exec rake rdoc:coverage"
  end

  task docs: %w[safe_rdoc_coverage rubycritic reuse:lint]
  task code: %w[rubocop rubycritic]
  task licenses: %w[reuse:lint]
  task all: %w[docs code licenses rbs workflows shell alibi]

  # actionlint runs shellcheck over each step's script only when it finds
  # it, and passes without a word when it does not, so a missing shellcheck
  # fails here instead.
  desc "Check the GitHub Actions workflows with actionlint, and their scripts with shellcheck"
  task :workflows do
    shellcheck = LintFiles.which("shellcheck")
    abort "❌ lint:workflows needs shellcheck on PATH; mise install puts it there" unless shellcheck

    sh "actionlint", "-shellcheck=#{shellcheck}"
  end

  desc "Check the shell scripts git tracks with shellcheck"
  task :shell do
    scripts = LintFiles.shell(Dir.pwd)
    sh "shellcheck", *scripts unless scripts.empty?
  end

  # The compiler checks the launcher's warnings, and runs its static
  # analyzer, when rake ruby builds it, which needs Ruby's headers;
  # formatting needs nothing, so it runs in the gate.
  # Alibi fails on each match of a pattern an alibi file bans that has no
  # alibi of its own: the ways to switch a check off, which CONTRIBUTING.md
  # and AGENTS.md forbid, and each group of what the rubies may fail, skip,
  # or lack (tasks/ruby_spec/allowed.yml). It checks nothing without alibi,
  # so a missing alibi fails here, as a missing shellcheck fails
  # lint:workflows. It runs outside the bundle, which puts the binstubs of
  # its gems first on PATH, where a gem named alibi would shadow the
  # release mise installs.
  desc "Check that nothing switches a check off, or lets a ruby fail an example, without an alibi, with Alibi (.config/alibi)"
  task :alibi do
    abort "❌ lint:alibi needs alibi on PATH; mise install puts it there" unless LintFiles.which("alibi")

    Bundler.with_unbundled_env { sh "alibi" }
  end

  namespace :fix do
    desc "Auto-fix RuboCop offenses (most aggressive)"
    task :rubocop do
      require "rubocop"
      files = LintFiles.ruby(Dir.pwd)
      next if files.empty?

      RuboCop::CLI.new.run(["--autocorrect-all", "--force-exclusion", *files]).zero? or abort "❌ RuboCop found offenses"
    end

    desc "Normalize the SPDX headers that Ruby files carry"
    task reuse: %w[reuse:normalize_ruby]

    desc "Run all auto-fix tasks"
    task all: %w[lint:fix:rubocop lint:fix:reuse]
  end
end

desc "Run all lint auto-fix tasks"
task("lint:fix") { Rake::Task["lint:fix:all"].invoke }

# Aliases for convenience
task "rubocop:autocorrect_all" => "lint:fix:rubocop"

desc "Run all lint tasks"
task(:lint) { Rake::Task["lint:all"].invoke }
