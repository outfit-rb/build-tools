# frozen_string_literal: true

require "open3"
require_relative "github_api"

# Whether an earlier run of ci.yml built and checked the rubies of the
# commit checked out at +root+: whether that commit has the same files,
# apart from those that reach no ruby (LEFT_OUT), as one whose rubies
# passed.
#
# It compares whole trees, never what a push changed, so a change whose
# own run was replaced by a newer push, or failed, still counts, and a
# revert to files that passed is proven at once. Two answers of GitHub's
# name the commits whose rubies passed, so nothing is stored:
#
# - the newest successful runs of ci.yml on trunk, each of which built
#   the rubies or found them proven; and
# - the newest published release, which ci.yml makes only once its run's
#   other jobs passed. The run of a release's changelog commit can start
#   before the run that released has ended.
#
# A run or a release from before ci.yml built rubies proves nothing, and
# never counts, since its ci.yml is another.
#
# In a checkout with its whole history and its tags:
#
#   ruby tasks/ruby_proof.rb < TOKEN
#
# writes proven=true or proven=false, as a line of GITHUB_OUTPUT.
class RubyProof
  # The workflow whose successful runs passed the rubies, and its branch.
  WORKFLOW = "ci.yml"
  BRANCH = "trunk"

  # How many of the newest successful runs count, one page of GitHub's
  # answer.
  RUNS = 50

  # The files that reach no ruby that ci.yml builds and checks, as git's
  # glob pathspecs. A file that no pattern here matches counts as one
  # that does, so a new file builds every ruby until someone adds it.
  # ci.yml, this file, and what it requires have to stay out of the list,
  # or a change to what counts as proof would go unproven.
  #
  # source.yml, with its script and its task, makes Ruby's source from a
  # commit of master, which no run of ci.yml does, so a build here would
  # say nothing about a change to them. The rest of test/ counts, since
  # the release's license checks make their GPL code with
  # test/support/binaries.rb (GplPlanter).
  LEFT_OUT = %w[
    *.md
    docs/**
    test/*.rb
    test/coverage/**
    test/fixtures/ca-bundle.pem
    test/fixtures/mspec/**
    test/fixtures/pin_watch/**
    test/integration/**
    sig/**
    LICENSES/**
    .config/alibi/**
    .config/cutter.yml
    .config/reuse/**
    .rubocop.yml
    .simplecov
    REUSE.toml
    Rakefile
    Steepfile
    bin/check
    inputs/upstreams.yml
    .github/workflows/build-cop.yml
    .github/workflows/docs.yml
    .github/workflows/fast.yml
    .github/workflows/pin-watch.yml
    .github/workflows/pins.yml
    .github/workflows/ruby-issues.yml
    .github/workflows/ruby-watch.yml
    .github/workflows/source.yml
    .github/workflows/vulnerabilities.yml
    .github/workflows/vulnerability-watch.yml
    .github/scripts/pin-watch.sh
    .github/scripts/release-docs.sh
    .github/scripts/ruby-source.sh
    tasks/*.rake
    tasks/caller_workflows.rb
    tasks/changelog.rb
    tasks/coverage_floors.rb
    tasks/fast_check.rb
    tasks/lint_files.rb
    tasks/patches_pin.rb
    tasks/pin_check.rb
    tasks/pin_hold.rb
    tasks/pin_move.rb
    tasks/pin_watch.rb
    tasks/pin_watch/**
    tasks/rbs_parity.rb
    tasks/release_docs.rb
    tasks/release_docs/**
    tasks/ruby_commit.rb
    tasks/ruby_header.rb
    tasks/ruby_issues.rb
    tasks/ruby_watch.rb
    tasks/test_tiers.rb
    tasks/tools_pin.rb
    tasks/vulnerability_watch.rb
    tasks/vulnerability_watch/**
    tasks/warning_gate.rb
  ].freeze

  # +github+ is a GitHubAPI of the repository, and +err+ takes what this
  # is about to ask and what it finds.
  def initialize(github:, root:, err:)
    @github = github
    @root = root
    @err = err
  end

  def proven?
    commit = passed.find { |each| same_rubies?(each) }
    @err.puts(commit ? "#{commit} built and checked these rubies, and passed" : "No commit whose rubies passed has these files")
    !commit.nil?
  end

  # The commits whose rubies passed, as names git takes.
  private def passed
    @err.puts("Asking GitHub for the newest successful runs of #{WORKFLOW} on #{BRANCH}, and for the newest release")
    runs = @github.get("actions/workflows/#{WORKFLOW}/runs", branch: BRANCH, status: "success", per_page: RUNS)
    commits = runs.fetch("workflow_runs").map { |run| run.fetch("head_sha") }
    [*commits.uniq, "refs/tags/#{@github.get('releases/latest').fetch('tag_name')}"]
  end

  # A commit the checkout lacks fails git, which then says why, and
  # proves nothing.
  private def same_rubies?(commit)
    left_out = LEFT_OUT.map { |pattern| ":(exclude,glob)#{pattern}" }
    output, status = Open3.capture2e("git", "-C", @root, "diff", "--quiet", "--ignore-submodules=none", commit, "HEAD", "--", ".", *left_out)
    @err.puts(output) unless output.empty?
    status.success?
  end

  # Runs the command line, with the GitHub token on +stdin+ and the
  # repository as GITHUB_REPOSITORY in +env+, and returns the exit
  # status, 0 or 1. It asks GitHub through the object +github+ makes from
  # the repository and token.
  def self.main(stdin:, env:, out: $stdout, err: $stderr, root: Dir.pwd, github: GitHubAPI.method(:new))
    token = stdin.read.strip
    if token.empty?
      err.puts "ruby tasks/ruby_proof.rb: no GitHub token on standard input"
      return 1
    end

    proof = new(github: github.call(repository: env.fetch("GITHUB_REPOSITORY"), token:), root:, err:)
    out.puts "proven=#{proof.proven?}"
    0
  end
end

exit RubyProof.main(stdin: $stdin, env: ENV) if $PROGRAM_NAME == __FILE__
