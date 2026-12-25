# frozen_string_literal: true

require "time"
require_relative "github_api"
require_relative "pin_hold"
require_relative "pin_watch"

# Starts a calling repository's pin watch soon after Ruby publishes a
# release newer than the caller's pin of Ruby. On its daily schedule
# alone, the pin can stay behind for a day or more.
#
# It asks for Ruby's list of its releases, and GitHub about the pin
# watch's runs, and moves nothing itself: the pin watch does, under its
# own checks. It reads the release as the pin watch does
# (tasks/pin_watch.rb), so it starts none for a release the pin watch
# would leave, such as a preview, one on its way, or one whose move was
# reverted (tasks/pin_hold.rb).
#
# In a calling repository's checkout with its history:
#
#   ruby tasks/ruby_watch.rb --caller DIR [--pin-watch FILE] < TOKEN
class RubyWatch
  # The upstream of inputs/upstreams.yml whose releases it watches.
  UPSTREAM = PinHold::RUBY

  # The caller's pin watch, a workflow file of its repository's, on
  # GitHub.
  class PinWorkflow < Data.define(:github, :file)
    # The login of the runs that a run's token starts, as the watch's job
    # starts them.
    STARTER = "github-actions[bot]"

    # How long after the watch starts a run it starts no other, so that a
    # move that keeps failing is tried 8 times a day and no more.
    PAUSE = 3 * 60 * 60

    # How many of the newest runs are read, far more than PAUSE and one
    # run under way can hold.
    RUNS = 30

    # Whether a run is under way, or the watch started one less than
    # PAUSE before +now+. A finished run that the schedule or a person
    # started does not count, since it may have read Ruby's releases
    # before the newest was among them.
    def moving?(now)
      github.get("actions/workflows/#{file}/runs", per_page: RUNS).fetch("workflow_runs").any? do |run|
        run.fetch("status") != "completed" || recently_started_here?(run, now)
      end
    end

    # Starts a run on trunk that pushes its moves.
    def start
      github.post("actions/workflows/#{file}/dispatches", ref: "trunk", inputs: { push: "true" })
    end

    private def recently_started_here?(run, now)
      run.fetch("event") == "workflow_dispatch" && run.dig("actor", "login") == STARTER && now - Time.iso8601(run.fetch("created_at")) < PAUSE
    end
  end

  # +root+ is the caller's checkout and +tools+ that of
  # outfit-rb/build-tools, +fetch+ asks for Ruby's releases, and
  # +pin_watch+ is the caller's PinWorkflow. +out+ takes what it found,
  # and +err+ what it is about to ask.
  def initialize(root:, tools:, fetch:, pin_watch:, out:, err:)
    @root = root
    @tools = tools
    @fetch = fetch
    @pin_watch = pin_watch
    @out = out
    @err = err
  end

  # Starts the pin watch when the pin of Ruby is behind and no run is
  # moving it, as of +now+. Raises PinWatch::Error when Ruby's releases
  # could not be read, which is not the same as none being newer.
  def call(now)
    finding = find
    raise PinWatch::Error, finding.error if finding.error

    @out.puts(finding.summary)
    start(now) if finding.status == :newer
  end

  private def find
    watch = PinWatch.load(@root, tools: @tools)
    ruby = watch.upstreams.find { |upstream| upstream.name == UPSTREAM } or raise PinWatch::Error, "inputs/sources.yml pins no Ruby"
    held = ruby.with(reverted: PinHold.read(@root, tools: @tools)[UPSTREAM])
    @err.puts("Asking #{ruby.url} for Ruby's releases")
    watch.with(upstreams: [held]).run(@fetch).first
  end

  private def start(now)
    file = @pin_watch.file
    @err.puts("Asking GitHub for the newest runs of #{file}")
    return @out.puts("A run of #{file} is under way, or this watch started one less than 3 hours ago.") if @pin_watch.moving?(now)

    @err.puts("Asking GitHub to start #{file} on trunk")
    @pin_watch.start
    @out.puts("Started #{file} on trunk.")
  end

  # How a caller starts the task.
  USAGE = "usage: ruby tasks/ruby_watch.rb --caller DIR [--pin-watch FILE] < TOKEN"

  # What `ruby tasks/ruby_watch.rb` does with its command line +args+, the
  # GitHub token on +stdin+, and the repository as GITHUB_REPOSITORY in
  # +env+: returns the exit status, 0, or 1 when Ruby's releases or
  # GitHub could not be read, or GitHub refused to start the run. It asks
  # GitHub through the object +github+ makes from the repository and token.
  def self.main(args, stdin:, env:, fetch: PinWatch::Fetch.new, tools: File.expand_path("..", __dir__),
    github: GitHubAPI.method(:new), out: $stdout, err: $stderr, now: Time.now
  )
    args = args.dup
    option = -> (name) { (index = args.index(name)) && args.slice!(index, 2).last }
    root = option.("--caller") or return refuse(err, USAGE)
    file = option.("--pin-watch") || "pins.yml"
    token = stdin.read.strip
    return refuse(err, "ruby tasks/ruby_watch.rb: no GitHub token on standard input") if token.empty?

    pin_watch = PinWorkflow.new(github: github.call(repository: env.fetch("GITHUB_REPOSITORY"), token:), file:)
    new(root: File.expand_path(root), tools:, fetch:, pin_watch:, out:, err:).call(now)
    0
  rescue PinWatch::Error, GitHubAPI::Error => e
    refuse(err, "::error::#{e.message}")
  end

  private_class_method def self.refuse(err, message)
    err.puts(message)
    1
  end
end

exit RubyWatch.main(ARGV, stdin: $stdin, env: ENV) if $PROGRAM_NAME == __FILE__
