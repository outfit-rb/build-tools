# frozen_string_literal: true

require_relative "release_name"

# Keeps one open issue for each platform whose ruby a caller's run of
# rubies.yml couldn't release, through +github+, a GitHubAPI of the
# caller, saying on +out+ what it is about to do before each request.
#
# With report-failures, a build job that couldn't build its platform's
# ruby, or whose ruby failed ruby/spec, leaves a record of it in the run
# (Failure) instead of failing. For each record, this opens an issue
# titled for the platform, or writes the failure into the one that is
# open; once the caller publishes a release that holds the platform's
# ruby, it closes that issue. An issue of the platform that a person
# closed while the ruby still fails is no longer open, so the next
# failure opens another.
#
#   ruby tasks/ruby_issues.rb RECORDS RUN [TAG] < TOKEN
class RubyIssues
  # A record that a build job didn't write.
  class Error < StandardError; end

  # The start of the title of every issue this keeps; the platform's
  # name ends it.
  TITLE = "Can't release the ruby for"

  # What a build job's record says failed, by the name of its step.
  STEPS = {
    "build" => "couldn't build the ruby for %s. The end of what the build wrote:",
    "check" => "built the ruby for %s, and it failed ruby/spec. The end of what the check wrote:",
  }.freeze

  # The most characters of a step's output a Failure keeps, from its
  # end, so that an issue's text stays within GitHub's 65,536.
  KEPT = 20_000

  # What rubies.yml's build job recorded of the ruby of +platform+ that
  # it couldn't release: the +step+ that failed, a key of STEPS, and the
  # end of what that step wrote, its +output+.
  Failure = Data.define(:platform, :step, :output) do
    # The records in +folder+, one folder for each platform, holding the
    # files step and output.txt, sorted by platform; none when +folder+
    # doesn't exist, as when no build job wrote one. Raises Error for a
    # folder named for no platform, or a step not in STEPS.
    def self.all(folder)
      return [] unless File.directory?(folder)

      Dir.children(folder).sort.map { |platform| read(File.join(folder, platform)) }
    end

    # The record in the folder +path+.
    def self.read(path)
      platform = File.basename(path)
      raise Error, "#{path} is the record of no platform" unless ReleaseName::PLATFORMS.key?(platform)

      step = File.read(File.join(path, "step")).strip
      raise Error, "#{path} records the step #{step}, not #{STEPS.keys.join(' or ')}" unless STEPS.key?(step)

      output = File.read(File.join(path, "output.txt"), encoding: "UTF-8").scrub.gsub(/\e\[[0-9;]*[A-Za-z]/, "")
      new(platform:, step:, output: output[-KEPT..] || output)
    end

    # The title of the platform's issue.
    def title = "#{TITLE} #{platform}"

    # What failed in the run at the URL +run+, with the end of the
    # step's output in a block whose fence no run of backticks in it
    # matches.
    def text(run)
      fence = "`" * [3, *output.scan(/`+/).map { |ticks| ticks.size + 1 }].max
      "#{run} #{format(STEPS.fetch(step), platform)}\n\n#{fence}text\n#{output.chomp}\n#{fence}\n"
    end
  end

  # What each issue says after the first failure.
  FOOTER = "outfit-rb/build-tools' `ruby-issues.yml` writes each later run that can't release this ruby here, and closes this issue once a release holds it."
  private_constant :FOOTER

  def initialize(github, out)
    @github = github
    @out = out
  end

  # Opens an issue for each of +failures+ whose platform has none open,
  # and writes each other into its platform's open issue, with the URL
  # +run+ of the run that failed.
  def report(failures, run)
    return if failures.empty?

    issues = open_issues
    failures.each do |failure|
      issue = issues.find { |each| each.fetch("title") == failure.title }
      if issue
        @out.puts("Commenting on issue #{issue.fetch('number')}: #{failure.title}")
        @github.post("issues/#{issue.fetch('number')}/comments", body: failure.text(run))
      else
        @out.puts("Opening an issue: #{failure.title}")
        @github.post("issues", title: failure.title, body: "#{failure.text(run)}\n#{FOOTER}\n")
      end
    end
  end

  # Closes the open issue of each platform whose ruby the published
  # release +tag+ holds.
  def close(tag)
    @out.puts("Reading the release #{tag}")
    release = @github.get("releases/tags/#{tag}")
    names = release.fetch("assets").map { |asset| asset.fetch("name") }
    held = ReleaseName::PLATFORMS.keys.select { |platform| names.any? { |name| archive?(name, platform) } }
    open_issues.each do |issue|
      platform = held.find { |each| issue.fetch("title") == "#{TITLE} #{each}" }
      next unless platform

      number = issue.fetch("number")
      @out.puts("Closing issue #{number}: #{issue.fetch('title')}")
      @github.post("issues/#{number}/comments", body: "#{release.fetch('html_url')} holds the ruby for #{platform}.")
      @github.patch("issues/#{number}", state: "closed", state_reason: "completed")
    end
  end

  private def open_issues
    @out.puts("Listing the repository's open issues")
    @github.list("issues", state: "open").reject { |issue| issue.key?("pull_request") }
  end

  # Whether +name+ is the archive of +platform+'s ruby (ReleaseName.assets),
  # of any version of Ruby.
  private def archive?(name, platform) = name.start_with?("ruby-") && name.end_with?(".#{ReleaseName.platform(platform)}.tar.gz")
end

if $PROGRAM_NAME == __FILE__
  records, run, tag, *rest = ARGV
  abort "usage: ruby tasks/ruby_issues.rb RECORDS RUN [TAG] < TOKEN" unless run && rest.empty?

  require_relative "github_api"
  token = $stdin.read.strip
  abort "ruby tasks/ruby_issues.rb: no GitHub token on standard input" if token.empty?

  issues = RubyIssues.new(GitHubAPI.new(repository: ENV.fetch("GITHUB_REPOSITORY"), token:), $stderr)
  issues.report(RubyIssues::Failure.all(records), run)
  issues.close(tag) unless tag.to_s.empty?
end
