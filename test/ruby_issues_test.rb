# frozen_string_literal: true

require "stringio"
require "tmpdir"
require_relative "test_helper"
require_relative "../tasks/ruby_issues"

# A caller whose release holds each ruby that built keeps one open issue
# for each platform whose ruby a run couldn't build or check: a run
# opens it, or writes its failure into the one open already, and closes
# it once a release holds that platform's ruby again.
class RubyIssuesTest < Minitest::Test
  RUN = "https://github.com/outfit-rb/builds-dev/actions/runs/7"

  # Stands in for GitHubAPI, with the repository's open issues and its
  # releases, writing down each change asked of it.
  class Repository
    attr_reader :changes

    def initialize(issues, releases = {})
      @issues = issues
      @releases = releases
      @changes = []
    end

    def list(path, **query)
      raise "listed #{path} #{query}" unless path == "issues" && query == { state: "open" }

      @issues
    end

    def get(path) = @releases.fetch(path.delete_prefix("releases/tags/"))

    def post(path, **fields) = @changes << [:post, path, fields]

    def patch(path, **fields) = @changes << [:patch, path, fields]
  end

  def issue(number, title, pull_request: false)
    { "number" => number, "title" => title, **(pull_request ? { "pull_request" => {} } : {}) }
  end

  def failure(platform, step: "build", output: "error: unknown type name '__u32'\n")
    RubyIssues::Failure.new(platform:, step:, output:)
  end

  def test_a_failure_opens_an_issue_with_what_failed_and_the_run
    repository = Repository.new([issue(3, "Can't release the ruby for android", pull_request: true)])
    out = StringIO.new

    RubyIssues.new(repository, out).report([failure("android")], RUN)

    assert_equal [[:post, "issues", { title: "Can't release the ruby for android", body: <<~MARKDOWN }]], repository.changes
      #{RUN} couldn't build the ruby for android. The end of what the build wrote:

      ```text
      error: unknown type name '__u32'
      ```

      outfit-rb/build-tools' `ruby-issues.yml` writes each later run that can't release this ruby here, and closes this issue once a release holds it.
    MARKDOWN
    assert_equal ["Listing the repository's open issues", "Opening an issue: Can't release the ruby for android"], out.string.lines(chomp: true)
  end

  def test_a_failure_of_a_platform_with_an_open_issue_is_written_into_it
    repository = Repository.new([issue(5, "Can't release the ruby for x86_64-linux-musl")])

    RubyIssues.new(repository, StringIO.new).report([failure("x86_64-linux-musl", step: "check", output: "1 failure\n")], RUN)

    assert_equal [[:post, "issues/5/comments", { body: <<~MARKDOWN }]], repository.changes
      #{RUN} built the ruby for x86_64-linux-musl, and it failed ruby/spec. The end of what the check wrote:

      ```text
      1 failure
      ```
    MARKDOWN
  end

  def test_a_run_with_no_failure_asks_github_nothing
    out = StringIO.new

    RubyIssues.new(Repository.new(nil), out).report([], RUN)

    assert_empty out.string
  end

  # A fence one backtick longer than any run of backticks in the output
  # keeps the output's own backticks from ending the block.
  def test_the_output_s_own_backticks_stay_inside_its_block
    text = failure("android", output: "```ruby\n````\n").text(RUN)

    assert_includes text, "`````text\n```ruby\n````\n`````\n"
  end

  def test_a_release_closes_the_issue_of_each_platform_it_holds
    release = {
      "html_url" => "https://github.com/outfit-rb/builds-dev/releases/tag/v0.2.0",
      "assets" => %w[ruby-4.1.0-dev.x86_64_linux_musl.tar.gz ruby-4.1.0-dev.x86_64_linux_musl.spdx.json SHA256SUMS ruby-4.1.0-dev.android.notices.txt]
        .map { |name| { "name" => name } },
    }
    repository = Repository.new([
      issue(5, "Can't release the ruby for x86_64-linux-musl"),
      issue(6, "Can't release the ruby for x86_64-linux"),
      issue(7, "Can't release the ruby for android"),
    ], { "v0.2.0" => release })
    out = StringIO.new

    RubyIssues.new(repository, out).close("v0.2.0")

    assert_equal [
      [:post, "issues/5/comments", { body: "#{release.fetch('html_url')} holds the ruby for x86_64-linux-musl." }],
      [:patch, "issues/5", { state: "closed", state_reason: "completed" }],
    ], repository.changes, "a release that holds a platform's notices without its archive holds no ruby of it"
    assert_equal ["Reading the release v0.2.0", "Listing the repository's open issues", "Closing issue 5: Can't release the ruby for x86_64-linux-musl"],
      out.string.lines(chomp: true)
  end

  def test_a_build_job_s_records_are_read_from_their_folder
    Dir.mktmpdir do |folder|
      record(folder, "android", "build\n", "\e[31merror\e[0m: patch failed\n")
      record(folder, "ios", "check\n", "fine\n")

      assert_equal [failure("android", output: "error: patch failed\n"), failure("ios", step: "check", output: "fine\n")],
        RubyIssues::Failure.all(folder)
    end
  end

  def test_a_folder_no_job_wrote_holds_no_failure
    assert_empty RubyIssues::Failure.all(File.join(Dir.tmpdir, "no-such-folder-#{Process.pid}"))
  end

  def test_a_record_of_no_platform_or_no_step_is_refused
    Dir.mktmpdir do |folder|
      record(folder, "plan9", "build\n", "")

      error = assert_raises(RubyIssues::Error) { RubyIssues::Failure.all(folder) }
      assert_equal "#{File.join(folder, 'plan9')} is the record of no platform", error.message
    end
    Dir.mktmpdir do |folder|
      record(folder, "ios", "lint\n", "")

      error = assert_raises(RubyIssues::Error) { RubyIssues::Failure.all(folder) }
      assert_equal "#{File.join(folder, 'ios')} records the step lint, not build or check", error.message
    end
  end

  # An issue's text holds at most 65,536 characters.
  def test_only_the_end_of_a_long_output_is_kept
    Dir.mktmpdir do |folder|
      record(folder, "ios", "build\n", "#{'x' * 30_000}\nlast line\n")

      output = RubyIssues::Failure.all(folder).first.output
      assert_equal RubyIssues::KEPT, output.size
      assert output.end_with?("x\nlast line\n")
    end
  end

  private def record(folder, platform, step, output)
    path = File.join(folder, platform)
    Dir.mkdir(path)
    File.write(File.join(path, "step"), step)
    File.write(File.join(path, "output.txt"), output)
  end

  MAPPING = [
    "Ruby's LEGAL lists lib/new under the terms of lib/bundler/vendor/thor, MIT, and inputs/licenses.yml's legal doesn't name it",
  ].freeze

  # The paths to map come in a record of each build job, most of them the
  # same, and the issue lists each once.
  def test_the_paths_to_map_are_each_record_s_lines_each_once
    Dir.mktmpdir do |folder|
      File.write(File.join(folder, "android.txt"), "#{MAPPING.first}\nb\n")
      File.write(File.join(folder, "ios.txt"), "b\n#{MAPPING.first}\n")
      File.binwrite(File.join(folder, "legal-source.tar.gz"), "\x1f\x8b".b)

      assert_equal [MAPPING.first, "b"], RubyIssues.lines(folder)
    end
    assert_empty RubyIssues.lines(File.join(Dir.tmpdir, "no-such-folder"))
  end

  # The issue of the paths to map opens with them, follows them while it
  # is open, and closes once a release's builds find none.
  def test_the_paths_to_map_keep_one_issue_until_a_releases_builds_find_none
    opened = Repository.new([])
    RubyIssues.new(opened, StringIO.new).keep(RubyIssues::TO_MAP, MAPPING, "")
    body = opened.changes.first.last.fetch(:body)

    assert_equal [:post, "issues", RubyIssues::TO_MAP.title], [*opened.changes.first.first(2), opened.changes.first.last.fetch(:title)]
    assert_includes body, "- #{MAPPING.first}\n"
    open = { "number" => 9, "title" => RubyIssues::TO_MAP.title, "body" => body }
    same = Repository.new([open])
    RubyIssues.new(same, StringIO.new).keep(RubyIssues::TO_MAP, MAPPING, "")
    assert_empty same.changes
    changed = Repository.new([open])
    RubyIssues.new(changed, StringIO.new).keep(RubyIssues::TO_MAP, ["another"], "")
    assert_equal [:patch, "issues/9"], changed.changes.first.first(2)
    kept = Repository.new([open])
    RubyIssues.new(kept, StringIO.new).keep(RubyIssues::TO_MAP, [], "")
    assert_empty kept.changes
    closed = Repository.new([open])
    out = StringIO.new
    RubyIssues.new(closed, out).keep(RubyIssues::TO_MAP, [], "v4.1.0")
    comment = [:post, "issues/9/comments", { body: "The builds of the release v4.1.0 found nothing to map." }]
    assert_equal [comment, [:patch, "issues/9", { state: "closed", state_reason: "completed" }]], closed.changes
    assert_includes out.string, "Closing issue 9: #{RubyIssues::TO_MAP.title}"
    none = Repository.new([])
    RubyIssues.new(none, StringIO.new).keep(RubyIssues::TO_MAP, [], "v4.1.0")
    assert_empty none.changes
  end

  OUTDATED = "listed in tasks/ruby_spec/failing as failing on ios, and didn't fail, or ruby/spec no longer has it: core: Dir.home works"

  def test_the_examples_a_list_has_out_of_date_keep_an_issue_of_their_own
    repository = Repository.new([{ "number" => 9, "title" => RubyIssues::TO_MAP.title, "body" => "" }])

    RubyIssues.new(repository, StringIO.new).keep(RubyIssues::LISTS, [OUTDATED], "v4.1.0")

    _, path, fields = repository.changes.fetch(0)
    assert_equal ["issues", RubyIssues::LISTS.title], [path, fields.fetch(:title)]
    assert_includes fields.fetch(:body), "\n\n- #{OUTDATED}\n\noutfit-rb/build-tools' `ruby-issues.yml` keeps this list"
  end

  # GitHub refuses an issue of more than 65,536 characters, which would
  # fail the job that keeps the issues.
  def test_a_long_list_is_cut_to_what_an_issue_holds_and_says_how_many_more_there_are
    lines = Array.new(1000) { |index| format("%0200d", index) }

    body = RubyIssues::LISTS.body(lines)

    assert_operator body.size, :<, 65_536
    assert_includes body, "- #{lines.first}\n"
    assert_includes body, "- and #{1000 - body.scan(/^- 0/).size} more, which the run's artifacts hold\n"
  end

  # The command reads the token from its standard input, the repository
  # from the environment, and gives GitHub what each of its
  # arguments calls for, in order: the failures, the release, the paths,
  # the lists.
  def test_the_command_reports_closes_and_maps_with_the_repository_and_token_it_is_given
    Dir.mktmpdir do |folder|
      records = File.join(folder, "unreleased")
      Dir.mkdir(records)
      record(records, "android", "build\n", "boom\n")
      mapping = File.join(folder, "legal")
      Dir.mkdir(mapping)
      File.write(File.join(mapping, "android.txt"), "#{MAPPING.first}\n")
      lists = File.join(folder, "spec-lists")
      Dir.mkdir(lists)
      File.write(File.join(lists, "ios.txt"), "#{OUTDATED}\n")
      repository = Repository.new([], { "v0.2.0" => { "html_url" => "https://example.test/v0.2.0", "assets" => [] } })
      made = []
      github = -> (**arguments) { repository.tap { made << arguments } }
      err = StringIO.new

      status = RubyIssues.main([records, RUN, "v0.2.0", mapping, lists], stdin: StringIO.new("a-token\n"), env: { "GITHUB_REPOSITORY" => "outfit-rb/builds-dev" }, err:, github:)

      assert_equal 0, status
      assert_equal [{ repository: "outfit-rb/builds-dev", token: "a-token" }], made
      assert_equal [RubyIssues::Failure.new(platform: "android", step: "build", output: "boom\n").title, RubyIssues::TO_MAP.title, RubyIssues::LISTS.title],
        repository.changes.map { |_, _, fields| fields[:title] }
      assert_includes err.string, "Opening an issue: #{RubyIssues::TO_MAP.title}"
    end
  end

  def test_the_command_without_a_release_or_a_mapping_only_reports
    Dir.mktmpdir do |folder|
      repository = Repository.new([])

      status = RubyIssues.main([File.join(folder, "none"), RUN], stdin: StringIO.new("a-token"), env: { "GITHUB_REPOSITORY" => "outfit-rb/builds" },
        err: StringIO.new, github: -> (**) { repository })

      assert_equal 0, status
      assert_empty repository.changes
    end
  end

  def test_the_command_says_how_it_is_called_when_it_has_no_run_or_too_many_arguments
    [["records"], %w[records run tag mapping lists extra]].each do |argv|
      err = StringIO.new

      assert_equal 1, RubyIssues.main(argv, stdin: StringIO.new("a-token"), env: {}, err:)
      assert_equal "usage: ruby tasks/ruby_issues.rb RECORDS RUN [TAG [MAPPING [LISTS]]] < TOKEN\n", err.string
    end
  end

  def test_the_command_needs_a_token
    err = StringIO.new

    assert_equal 1, RubyIssues.main(["records", RUN], stdin: StringIO.new(" \n"), env: {}, err:)
    assert_equal "ruby tasks/ruby_issues.rb: no GitHub token on standard input\n", err.string
  end
end
