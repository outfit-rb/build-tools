# frozen_string_literal: true

require "stringio"
require "tmpdir"
require_relative "test_helper"
require_relative "../tasks/release_docs"

# The docs' regions of the examples of ruby/spec that a ruby may fail or
# skip, filled from the lists of the build-tools that built the release
# the docs show.
class ReleaseDocsExamplesTest < Minitest::Test
  RELEASES = "outfit-rb/builds"
  MASTER = "outfit-rb/builds-dev"
  TOOLS = "outfit-rb/build-tools"
  COMMIT = "0123456789abcdef0123456789abcdef01234567"

  # Stands in for GitHubAPI: what one repository answers, by path and ref.
  class Repository
    attr_reader :asked

    def initialize(answers)
      @answers = answers
      @asked = []
    end

    def get(path, **query)
      @asked << path
      @answers.fetch([path, query[:ref]]) { raise "asked #{path} #{query}" }
    end
  end

  ANDROID = <<~YAML
    - because: Android refuses an app a listing of /dev.
      evidence:
        - https://example.test/dev
        - https://example.test/selinux
      examples:
        "core: Dir.scan handles character devices": Lists `/dev`.
        "core: Kernel#system executes with `sh`": Executes a script.
    - because: An app has no terminal.
      varies: true
      evidence:
        - https://example.test/tty
      examples:
        "core: IO#tty? returns true": Opens /dev/tty – or skips.
  YAML

  MUSL = <<~YAML
    - because: musl logs nothing.
      evidence:
        - https://example.test/syslog
      examples:
        "library: Syslog.log accepts undefined priorities": Logs with 1337.
  YAML

  def setup
    @folder = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@folder)
  end

  def region(name, body = "") = "<!-- ruby-spec-examples: #{name} -->\n#{body}<!-- /ruby-spec-examples: #{name} -->\n"

  def test_each_region_holds_its_lists_examples_with_their_reasons_and_evidence
    page = write("docs/page.md", "Before.\n\n#{region('android', "old\n")}\nBetween.\n\n#{region('linux-musl')}After.\n")

    shown = docs(tools(lists: { "linux-musl" => MUSL, "android" => ANDROID })).update([page])

    assert_equal ["outfit-rb/builds v0.4.0, Ruby 5.0.0"], shown
    android = <<~MARKDOWN

      Android refuses an app a listing of /dev.

      Evidence: <https://example.test/dev>, <https://example.test/selinux>

      - `core: Dir.scan handles character devices`: Lists `/dev`.
      - `` core: Kernel#system executes with `sh` ``: Executes a script.

      An app has no terminal.

      Only on some computers or in some runs.

      Evidence: <https://example.test/tty>

      - `core: IO#tty? returns true`: Opens /dev/tty – or skips.

    MARKDOWN
    musl = <<~MARKDOWN

      musl logs nothing.

      Evidence: <https://example.test/syslog>

      - `library: Syslog.log accepts undefined priorities`: Logs with 1337.

    MARKDOWN

    assert_equal "Before.\n\n#{region('android', android)}\nBetween.\n\n#{region('linux-musl', musl)}After.\n", File.read(page, encoding: Encoding::UTF_8)
  end

  def test_a_region_follows_the_lists_and_is_written_only_when_it_changes
    page = write("docs/page.md", region("android"))
    docs(tools(lists: { "android" => ANDROID })).update([page])

    assert_empty docs(tools(lists: { "android" => ANDROID })).update([page])

    assert_equal ["outfit-rb/builds v0.4.0, Ruby 5.0.0"], docs(tools(lists: { "linux-musl" => MUSL })).update([page])
    assert_equal region("android", "\nThe lists have no example for this platform.\n\n"), File.read(page)
  end

  def test_a_release_whose_build_tools_has_no_lists_changes_no_region_and_the_rest_updates
    tools = Repository.new(["contents/tasks/ruby_spec", COMMIT] => [{ "name" => "failing.rb", "type" => "file" }])
    kept = region("android", "ruby-4.0.0.macos.tar.gz\n")
    page = write("docs/page.md", "ruby-5.0.0-preview2.macos.tar.gz\n#{kept}")

    assert_equal ["outfit-rb/builds v0.4.0, Ruby 5.0.0"], docs(tools).update([page])
    assert_equal "ruby-5.0.0.macos.tar.gz\n#{kept}", File.read(page)
  end

  def test_docs_with_no_region_ask_nothing_about_lists
    releases = releases_repository
    tools = Repository.new({})
    page = write("docs/page.md", "ruby-5.0.0-preview2.macos.tar.gz\n<!-- ruby-spec-examples: ios -->\nnever closed\n")

    docs(tools, releases:).update([page])

    assert_empty tools.asked
    assert_equal ["releases"], releases.asked
  end

  def test_a_release_whose_workflow_calls_no_rubies_is_an_error
    releases = releases_repository(workflow: "jobs: {}\n")
    page = write("docs/page.md", region("ios"))

    error = assert_raises(ReleaseDocs::Error) { docs(tools(lists: {}), releases:).update([page]) }
    assert_equal "outfit-rb/builds v0.4.0's .github/workflows/ci.yml calls no rubies.yml of outfit-rb/build-tools at a commit", error.message
  end

  def test_a_file_github_gives_without_its_content_is_an_error
    page = write("docs/page.md", region("ios"))
    releases = releases_repository(encoding: "none")

    error = assert_raises(ReleaseDocs::Error) { docs(tools(lists: {}), releases:).update([page]) }
    assert_equal "GitHub gives no content of outfit-rb/builds' .github/workflows/ci.yml at v0.4.0", error.message
  end

  def test_the_command_fills_the_regions_from_build_tools
    write("docs/page.md", region("android"))
    repositories = { RELEASES => releases_repository, MASTER => Repository.new({}), TOOLS => tools(lists: { "android" => ANDROID }) }
    message = File.join(@folder, "message.txt")
    err = StringIO.new

    status = ReleaseDocs.main(["--message", message, RELEASES, MASTER, File.join(@folder, "docs")], stdin: StringIO.new(""), err:, api: -> (name) { repositories.fetch(name) })

    assert_equal 0, status, err.string
    assert_includes File.read(message), "- outfit-rb/builds v0.4.0, Ruby 5.0.0\n"
  end

  private def docs(tools, releases: releases_repository)
    ReleaseDocs.new(releases: ReleaseDocs::Repository.new(name: RELEASES, github: releases), master: ReleaseDocs::Repository.new(name: MASTER, github: Repository.new({})),
      tools: ReleaseDocs::Repository.new(name: TOOLS, github: tools), cache: nil, out: StringIO.new)
  end

  # outfit-rb/builds, with one release, whose workflow calls rubies.yml.
  private def releases_repository(workflow: "    uses: outfit-rb/build-tools/.github/workflows/rubies.yml@#{COMMIT} # v0.30.0\n", encoding: "base64")
    assets = [{ "name" => "ruby-5.0.0.macos.tar.gz", "browser_download_url" => "https://example.test/ruby" }]
    release = { "tag_name" => "v0.4.0", "draft" => false, "prerelease" => false, "assets" => assets }
    Repository.new(["releases", nil] => [release], ["contents/.github/workflows/ci.yml", "v0.4.0"] => content(workflow, encoding:))
  end

  # outfit-rb/build-tools at COMMIT, with +lists+ in its failing folder.
  private def tools(lists:)
    answers = {
      ["contents/tasks/ruby_spec", COMMIT] => [{ "name" => "failing", "type" => "dir" }],
      ["contents/tasks/ruby_spec/failing", COMMIT] => [*lists.keys.map { { "name" => "#{it}.yml" } }, { "name" => "../x.yml" }],
    }
    lists.each { |name, yaml| answers[["contents/tasks/ruby_spec/failing/#{name}.yml", COMMIT]] = content(yaml) }
    Repository.new(answers)
  end

  private def content(text, encoding: "base64") = { "content" => [text].pack("m"), "encoding" => encoding }

  private def write(name, text)
    path = File.join(@folder, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
    path
  end
end
