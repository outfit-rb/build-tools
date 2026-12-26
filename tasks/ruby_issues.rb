# frozen_string_literal: true

require_relative "github_api"
require_relative "release_name"

# Keeps one open issue for each platform whose ruby a caller's run of
# rubies.yml couldn't release, through +github+, a GitHubAPI of the
# caller, saying on +out+ what it is about to do before each request.
#
# A build job that couldn't build its platform's ruby, or whose ruby
# failed ruby/spec, leaves a record of it in the run (Failure), and with
# report-failures succeeds. For each record, this opens an issue
# titled for the platform, or writes the failure into the one that is
# open; once the caller publishes a release that holds the platform's
# ruby, it closes that issue. An issue of the platform that a person
# closed while the ruby still fails is no longer open, so the next
# failure opens another.
#
# It keeps one more issue, for the paths of Ruby's LEGAL that the license
# map the rubies are built with should name, or no longer name, whose
# code the build placed by itself (LicenseAudit::LegalMap): each build
# job writes them in a record of its own (RubyBuilder#license), and this
# opens the issue with them, or writes them into the one that is open,
# and closes it once the caller publishes a release whose builds found
# none. It keeps another the same way for the examples of ruby/spec that
# a platform's list has out of date (RubySpec.record), since a list out
# of date holds no release.
#
#   ruby tasks/ruby_issues.rb RECORDS RUN [TAG [MAPPING [LISTS]]] < TOKEN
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
    held = ReleaseName::PLATFORMS.keys.select { |platform| names.any? { |name| ReleaseName.archive?(name, platform) } }
    open_issues.each do |issue|
      platform = held.find { |each| issue.fetch("title") == "#{TITLE} #{each}" }
      next unless platform

      number = issue.fetch("number")
      @out.puts("Closing issue #{number}: #{issue.fetch('title')}")
      @github.post("issues/#{number}/comments", body: "#{release.fetch('html_url')} holds the ruby for #{platform}.")
      @github.patch("issues/#{number}", state: "closed", state_reason: "completed")
    end
  end

  # An issue that holds what a person has to change here or in the
  # caller, a line for each, as the newest run found it: its +title+, the
  # +intro+ before the lines, the +footer+ after them, and the comment
  # +closing+ it, which takes the release's tag.
  Kept = Data.define(:title, :intro, :footer, :closing) do
    # The issue's text with +lines+: as many as fit in LINES characters,
    # and then how many more there are.
    def body(lines)
      size = 0
      shown = lines.take_while { |line| (size += line.size + 3) <= LINES }
      more = lines.size - shown.size
      items = shown.map { |line| "- #{line}\n" }
      items << "- and #{more} more, which the run's artifacts hold\n" if more.positive?
      "#{intro}#{items.join}\n#{footer}\n"
    end
  end

  # The most characters of its lines a Kept issue holds, so that its text
  # stays within GitHub's 65,536, which GitHub refuses to go over.
  LINES = 60_000

  # The issue of the paths of Ruby's LEGAL to map.
  TO_MAP = Kept.new(
    title: "Map the code Ruby's LEGAL lists anew",
    intro: <<~MARKDOWN,
      The license audit of the rubies found that Ruby's LEGAL, in the Ruby source they are built from, lists code that the `legal` of the `licenses.yml` they are built with doesn't name, under the same terms as code it names, or no longer lists code that `legal` names, which Ruby's source no longer holds. The build placed that code by the license of those terms. Name in `legal` the files of each ruby that each new path's code reaches, as `files` or `compiled_into`, and remove each path that LEGAL no longer lists:

    MARKDOWN
    footer: "outfit-rb/build-tools' `ruby-issues.yml` keeps this list as each run's builds find it, and closes this issue once a release's builds find none.",
    closing: "The builds of the release %s found nothing to map.",
  )

  # The issue of the examples and methods that a list has out of date.
  LISTS = Kept.new(
    title: "Update the lists of ruby/spec examples that a ruby may fail or skip",
    intro: <<~MARKDOWN,
      The checks of the rubies found the lists in outfit-rb/build-tools' `tasks/ruby_spec/allowed.yml` out of date with the ruby/spec of the Ruby they are built from. The rubies passed, since a list out of date is no fault of theirs. Take out each of these examples and methods, or correct its name, and give each group that changes an alibi again. An agent may prepare that, and may commit none of it until the maintainer has OK'd that exact change:

    MARKDOWN
    footer: "outfit-rb/build-tools' `ruby-issues.yml` keeps this list as each run's checks find it, and closes this issue once a release's checks find none.",
    closing: "The checks of the release %s found nothing out of date.",
  )

  # The lines of the records in +folder+, those of each .txt file, each
  # once, sorted; none when +folder+ doesn't exist. Only .txt files are
  # records, since the artifacts of the run whose names begin as the
  # records' do may include the caller's own.
  def self.lines(folder)
    Dir.glob(File.join(folder, "*.txt")).flat_map { |path| File.readlines(path, chomp: true, encoding: "UTF-8") }.reject(&:empty?).uniq.sort
  end

  # Opens the issue +kept+ with +lines+, or writes them into the one that
  # is open; with none, closes the open one when +tag+ names a published
  # release, whose run then found none.
  def keep(kept, lines, tag)
    issue = open_issues.find { |each| each.fetch("title") == kept.title }
    return finish(kept, issue, tag) if lines.empty?

    body = kept.body(lines)
    return if issue && issue["body"] == body

    @out.puts(issue ? "Updating issue #{issue.fetch('number')}: #{kept.title}" : "Opening an issue: #{kept.title}")
    issue ? @github.patch("issues/#{issue.fetch('number')}", body:) : @github.post("issues", title: kept.title, body:)
  end

  private def finish(kept, issue, tag)
    return unless issue && !tag.to_s.empty?

    number = issue.fetch("number")
    @out.puts("Closing issue #{number}: #{kept.title}")
    @github.post("issues/#{number}/comments", body: format(kept.closing, tag))
    @github.patch("issues/#{number}", state: "closed", state_reason: "completed")
  end

  private def open_issues
    @out.puts("Listing the repository's open issues")
    @github.list("issues", state: "open").reject { |issue| issue.key?("pull_request") }
  end

  # Runs the command line +argv+ gives, `RECORDS RUN [TAG [MAPPING [LISTS]]]`,
  # with the GitHub token on +stdin+ and the caller's repository as
  # GITHUB_REPOSITORY in +env+. It asks GitHub through the object +github+
  # makes from the repository and token (a GitHubAPI), says on +err+
  # what it does, and returns the exit status, 0 or 1.
  def self.main(argv, stdin:, env:, err: $stderr, github: GitHubAPI.method(:new))
    records, run, tag, mapping, lists, *rest = argv
    unless run && rest.empty?
      err.puts "usage: ruby tasks/ruby_issues.rb RECORDS RUN [TAG [MAPPING [LISTS]]] < TOKEN"
      return 1
    end

    token = stdin.read.strip
    if token.empty?
      err.puts "ruby tasks/ruby_issues.rb: no GitHub token on standard input"
      return 1
    end

    issues = new(github.call(repository: env.fetch("GITHUB_REPOSITORY"), token:), err)
    issues.report(Failure.all(records), run)
    issues.close(tag) unless tag.to_s.empty?
    { TO_MAP => mapping, LISTS => lists }.compact.each { |kept, folder| issues.keep(kept, lines(folder), tag) }
    0
  end
end

if $PROGRAM_NAME == __FILE__
  exit RubyIssues.main(ARGV, stdin: $stdin, env: ENV)
end
