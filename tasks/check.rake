# frozen_string_literal: true

# The fast check before a push (CONTRIBUTING.md, "Committing to the trunk"), which
# bin/check runs once the checkout is set up: each lint of the gate's
# that reads a file the commits about to be pushed change
# (tasks/fast_check.rb), over the files it changes
# where the lint can be narrowed so: RuboCop (on every file when its
# configuration or version changes), the shape of a Ruby file's header
# (tasks/ruby_header.rb), shellcheck, and actionlint; then REUSE, Alibi,
# Steep and the RBS checks when typed code changes, RDoc's coverage when
# documented code changes, and the unit tests, with their coverage, whose
# floors on this system it raises (rake coverage:floors). It runs each
# and then fails if any failed. It fails at once, having run nothing,
# when there are no commits since the base.
# RubyCritic, which fails nothing, and the integration tests are the
# gate's (rake), on every system, which CI runs after the push.
desc "The fast check before a push, of the commits since BASE (default: the upstream, or origin/trunk, and with neither it stops and asks for one; it fails when no commit is since BASE); bin/check sets up and runs it"
task :check, [:base] do |_task, arguments|
  require_relative "fast_check"
  require_relative "lint_files"
  require_relative "ruby_header"
  require "rubocop"

  root = Dir.pwd
  check = FastCheck.new(root:, base: arguments[:base])
  begin
    # The lints read the files the commits change, so with no commits
    # they would read none, and the run would end "passed" having
    # checked nothing.
    abort "❌ no commits since #{check.base[0, 12]}: there was nothing to check; pass the base the commits sit on, as bin/check BASE" if check.commits.empty?

    puts "Checking #{check.commits.size} commit(s) since #{check.base[0, 12]}"
  rescue FastCheck::Error => e
    abort "❌ #{e.message}"
  end
  failures = []

  targets = LintFiles.ruby(root)
  ruby = check.restyled? ? targets : check.among(targets)
  unless ruby.empty?
    puts "RuboCop on #{ruby.size} changed file(s)"
    failures << "RuboCop" unless RuboCop::CLI.new.run(["--force-exclusion", *ruby]).zero?
  end

  # The gate's lint:fix rewrites a header the check leaves be, and the
  # step "Fail if the gate changed a file" then fails the run.
  RubyHeader.check(root, check.present).each { |problem| failures << problem }

  # actionlint passes without a word when it finds no shellcheck, so a
  # missing shellcheck fails here, as it does in lint:workflows.
  shellcheck = LintFiles.which("shellcheck")
  {
    LintFiles.shell(root) => (shellcheck && [shellcheck]),
    LintFiles.workflows(root) => (shellcheck && ["actionlint", "-shellcheck=#{shellcheck}"]),
  }.each do |files, command|
    changed = check.among(files)
    next if changed.empty?
    next failures << "#{changed.join(' ')}: no shellcheck on PATH to check with; mise install puts it there" unless command

    sh(*command, *changed) do |ok, _status|
      failures << "#{File.basename(command.first)} on #{changed.join(' ')}" unless ok
    end
  end

  steps = [
    "reuse:lint",
    "lint:alibi",
    *(%w[steep rbs:validate rbs:parity] if check.typed?),
    *("lint:safe_rdoc_coverage" if check.documented?),
    "coverage:floors",
  ]
  steps.each do |step|
    Rake::Task[step].invoke
  rescue RuntimeError, SystemExit => e
    failures << "rake #{step}: #{e.message}"
  end

  abort "❌ bin/check failed:\n#{failures.map { |failure| "  #{failure}" }.join("\n")}" unless failures.empty?
  puts "✅ bin/check passed"
end
