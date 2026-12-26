# frozen_string_literal: true

require "stringio"
require "tmpdir"
require_relative "test_helper"
require_relative "../tasks/release_docs"

# What the rubies fail, skip, or lack, as the docs show it, from the
# build-tools that built the release the docs show.
class ReleaseDocsExceptionsTest < Minitest::Test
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

      Evidence: [`dev`](https://example.test/dev), [`selinux`](https://example.test/selinux)

      | Example | What it does |
      | - | - |
      | `core: Dir.scan handles character devices` | Lists `/dev`. |
      | `` core: Kernel#system executes with `sh` `` | Executes a script. |

      An app has no terminal.

      This happens only on some computers, or in some runs.

      Evidence: [`tty`](https://example.test/tty)

      | Example | What it does |
      | - | - |
      | `core: IO#tty? returns true` | Opens /dev/tty – or skips. |

    MARKDOWN
    musl = <<~MARKDOWN

      musl logs nothing.

      Evidence: [`syslog`](https://example.test/syslog)

      | Example | What it does |
      | - | - |
      | `library: Syslog.log accepts undefined priorities` | Logs with 1337. |

    MARKDOWN

    assert_equal "Before.\n\n#{region('android', android)}\nBetween.\n\n#{region('linux-musl', musl)}After.\n", File.read(page, encoding: Encoding::UTF_8)
  end

  def test_a_region_follows_the_lists_and_is_written_only_when_it_changes
    page = write("docs/page.md", region("android"))
    docs(tools(lists: { "android" => ANDROID })).update([page])

    assert_empty docs(tools(lists: { "android" => ANDROID })).update([page])

    assert_equal ["outfit-rb/builds v0.4.0, Ruby 5.0.0"], docs(tools(lists: { "linux-musl" => MUSL })).update([page])
    assert_equal region("android", "\nNothing is listed for this platform.\n\n"), File.read(page)
  end

  def test_a_release_whose_build_tools_has_no_lists_changes_no_region_and_the_rest_updates
    tools = Repository.new(["contents/tasks/ruby_spec", COMMIT] => [{ "name" => "failing.rb", "type" => "file" }])
    kept = region("android", "ruby-4.0.0.macos.tar.gz\n")
    page = write("docs/page.md", "ruby-5.0.0-preview2.macos.tar.gz\n#{kept}")

    assert_equal ["outfit-rb/builds v0.4.0, Ruby 5.0.0"], docs(tools).update([page])
    assert_equal "ruby-5.0.0.macos.tar.gz\n#{kept}", File.read(page)
  end

  # The two platforms share a reason, of which each has exceptions of its
  # own in two groups.
  FILE = <<~YAML
    - because: >-
        No terminal
        is there.
      varies: true
      evidence:
        - https://example.test/tty
      exceptions:
        - platforms: [linux, android]
          examples:
            "core: IO#tty? returns true": Opens `/dev/tty`.
        - platforms: [linux]
          examples:
            "core: IO.popen redirects": Reads a terminal.
          methods:
            IO#pressed?: Reads a key.
    - because: The ruby has no `fork`.
      evidence:
        - https://example.test/fork
      exceptions:
        - platforms: [android, plan9]
          methods:
            Process.fork: Calls it.
  YAML

  def test_the_page_has_every_exception_of_each_platform_with_its_reason
    text = page_of(FILE)

    assert_includes text, "| [macOS](#macos) | 0 | 0 |\n| [glibc Linux](#glibc-linux) | 2 | 1 |\n"
    assert_includes text, "| [Android](#android) | 1 | 1 |\n| [plan9](#plan9) | 0 | 1 |\n"
    assert_includes text, "A method is listed when Ruby defines it and the platform's rubies don't implement it."
    refute_includes text, "very platform"
    assert_equal <<~MARKDOWN, text[/^## macOS.*/m]
      ## macOS

      Nothing is listed for this platform.

      ## glibc Linux

      No terminal is there.

      This happens only on some computers, or in some runs.

      Evidence: [`tty`](https://example.test/tty)

      | Example | What it does |
      | - | - |
      | `core: IO#tty? returns true` | Opens `/dev/tty`. |
      | `core: IO.popen redirects` | Reads a terminal. |

      | Method | What it does |
      | - | - |
      | `IO#pressed?` | Reads a key. |

      ## musl Linux

      Nothing is listed for this platform.

      ## Windows

      Nothing is listed for this platform.

      ## iOS

      Nothing is listed for this platform.

      ## Android

      No terminal is there.

      This happens only on some computers, or in some runs.

      Evidence: [`tty`](https://example.test/tty)

      | Example | What it does |
      | - | - |
      | `core: IO#tty? returns true` | Opens `/dev/tty`. |

      The ruby has no `fork`.

      Evidence: [`fork`](https://example.test/fork)

      | Method | What it does |
      | - | - |
      | `Process.fork` | Calls it. |

      ## plan9

      The ruby has no `fork`.

      Evidence: [`fork`](https://example.test/fork)

      | Method | What it does |
      | - | - |
      | `Process.fork` | Calls it. |
    MARKDOWN
  end

  def test_the_page_opens_with_what_it_lists_and_says_which_release_and_specs_the_lists_are_of
    text = page_of(FILE)

    assert text.start_with?("# Exceptions to Ruby's specs\n\nRuby's specs describe how Ruby behaves, in examples that a program can run. This page"), text[0, 200]
    assert_includes text, "[outfit-rb/builds v0.4.0](https://github.com/outfit-rb/builds/releases/tag/v0.4.0)"
    assert_includes text, "[in Ruby 5.0.0's source](https://github.com/ruby/ruby/tree/v5.0.0/spec/ruby)"
  end

  # What FILE holds, as alibis, in the form that Alibi writes. It fences a
  # text with as many # as the text needs, as the second one's snippet is.
  ALIBIS = <<~'KDL'
    // Alibi wrote this file.
    format 1

    about #"""
        What the rubies may fail.
        """#
    files "tasks/ruby_spec/allowed.yml"
    pattern #"^[^\s#].*"#

    alibi "tasks/ruby_spec/allowed.yml" {
        id "0a916d4"
        snippet #"""
            no-terminal:
              varies: true
              exceptions:
                - platforms: [linux, android]
                  examples:
                    "core: IO#tty? returns true": Opens `/dev/tty`.
                - platforms: [linux]
                  examples:
                    "core: IO.popen redirects": Reads a terminal.
                  methods:
                    IO#pressed?: Reads a key.
            """#
        tried #"""
            A run at a terminal.
            """#
        evidence #"""
            https://example.test/tty
            """#
        unfixable #"""
            CI has none.
            """#
        reason #"""
            No terminal
            is there.
            """#
    }

    alibi "tasks/ruby_spec/allowed.yml" {
        id "31c3615"
        snippet ##"""
            no-fork:
              exceptions:
                - platforms: [android, plan9]
                  methods:
                    Process.fork: Calls it.
            """##
        tried #"""
            Nothing.
            """#
        evidence #"""
            https://example.test/fork
            """#
        unfixable #"""
            The system has none.
            """#
        reason #"""
            The ruby has no `fork`.
            """#
    }

    seal "sha256:00"
  KDL

  def test_the_page_from_the_alibis_is_the_page_from_the_file_that_had_the_reasons
    assert_equal page_of(FILE), page_of(ALIBIS, form: :alibis)
  end

  # What every platform shares is there once, and a platform with nothing
  # else says where the rest is.
  def test_the_page_has_what_every_platform_shares_once
    text = page_of(<<~YAML)
      - because: ruby/spec skips it.
        evidence:
          - https://github.com/ruby/ruby/blob/v5.0.0/spec/ruby/shared/quo.rb
        exceptions:
          - platforms: [linux, linux-musl, macos, windows, ios, android]
            examples:
              "library: BigDecimal#div | coerces": Divides | skips.
      - because: iOS starts no program.
        evidence:
          - https://github.com/outfit-rb/build-tools/issues/82#issuecomment-76
          - https://github.com/outfit-rb/build-tools/issues/82
          - https://example.test
        exceptions:
          - platforms: [ios]
            examples:
              "core: Kernel#system returns true": Runs `true`.
    YAML

    assert_includes text, "The examples that every platform shares have a list of their own.\n"
    assert_includes text, "| Platform | Examples |\n| - | - |\n| [Every platform](#every-platform) | 1 |\n| [macOS](#macos) | 0 |\n"
    refute_includes text, "A method is listed"
    assert_equal 1, text.scan("ruby/spec skips it.").size
    assert_includes text, "## Every platform\n\nruby/spec skips it.\n\nEvidence: [`quo.rb`](https://github.com/ruby/ruby/blob/v5.0.0/spec/ruby/shared/quo.rb)\n\n"
    assert_includes text, "| `library: BigDecimal#div \\| coerces` | Divides \\| skips. |\n\n## macOS\n\nNothing is listed for this platform but what [every platform](#every-platform) has.\n"
    assert_includes text, "Evidence: [outfit-rb/build-tools#82 (comment 76)](https://github.com/outfit-rb/build-tools/issues/82#issuecomment-76), " \
      "[outfit-rb/build-tools#82](https://github.com/outfit-rb/build-tools/issues/82), [example.test](https://example.test)\n"
  end

  # A build-tools can list what visionOS's rubies may fail before the
  # repository asks for them, and then nobody has such a ruby to look up.
  def test_visionos_is_on_the_page_of_a_release_that_holds_its_ruby_alone
    file = <<~YAML
      - because: ruby/spec skips it.
        evidence: [https://example.test/spec]
        exceptions:
          - platforms: [linux, linux-musl, macos, windows, ios, android, visionos]
            examples:
              "core: IO#read reads": Reads.
          - platforms: [visionos]
            examples:
              "core: IO#write writes": Writes.
    YAML

    without, with = [%w[macos], %w[macos visionos]].map { |words| page_of(file, words:) }

    refute_match(/visionos/i, without)
    [without, with].each { |text| assert_includes text, "| [Every platform](#every-platform) | 1 |\n" }
    assert_includes with, "| [visionOS](#visionos) | 1 |\n"
    assert_includes with, "## visionOS\n\nruby/spec skips it.\n"
  end

  def test_a_long_list_is_folded
    [[10, false], [11, true]].each do |size, folded|
      examples = Array.new(size) { |index| "        \"core: IO#read reads #{index}\": Reads.\n" }.join
      text = page_of("- because: No file is there.\n  evidence: [https://example.test/file]\n  exceptions:\n    - platforms: [ios]\n      examples:\n#{examples}")

      assert_equal folded, text.include?("<details>\n<summary>#{size} examples</summary>\n\n| Example | What it does |\n"), size
      assert_equal folded, text.include?("| `core: IO#read reads #{size - 1}` | Reads. |\n\n</details>\n"), size
    end
  end

  def test_a_page_that_is_right_already_is_no_change_whichever_folder_it_is_in
    path = write("docs/exceptions.md", "by hand\n")
    2.times.map { docs(tools(file: FILE)).update([path], page: path) }.then do |first, second|
      assert_equal ["outfit-rb/builds v0.4.0, Ruby 5.0.0"], first
      assert_empty second
    end
  end

  # A release made before the file has lists of examples, and one from
  # before them nothing.
  def test_the_page_of_a_release_made_before_the_file_comes_from_the_lists_it_had
    path = write("docs/exceptions.md", "by hand\n")
    docs(Repository.new(["contents/tasks/ruby_spec", COMMIT] => [])).update([], page: path)

    assert_equal "by hand\n", File.read(path)

    docs(tools(lists: { "linux-musl" => MUSL, "android" => ANDROID })).update([], page: path)

    assert_includes File.read(path), "## musl Linux\n\nmusl logs nothing.\n\nEvidence: [`syslog`](https://example.test/syslog)\n\n"
    assert_includes File.read(path), "| `library: Syslog.log accepts undefined priorities` | Logs with 1337. |\n"
  end

  def test_a_region_has_its_platforms_examples_of_the_file_and_no_methods
    page = write("docs/page.md", region("android"))

    docs(tools(file: FILE)).update([page])

    assert_equal region("android", "\nNo terminal is there.\n\nThis happens only on some computers, or in some runs.\n\nEvidence: [`tty`](https://example.test/tty)\n\n| Example | What it does |\n| - | - |\n| `core: IO#tty? returns true` | Opens `/dev/tty`. |\n\n"), File.read(page)
  end

  def test_docs_with_no_region_ask_nothing_about_lists
    releases = releases_repository
    tools = Repository.new({})
    page = write("docs/page.md", "ruby-5.0.0-preview2.macos.tar.gz\n<!-- ruby-spec-examples: ios -->\nnever closed\n")

    docs(tools, releases:).update([page])

    assert_empty tools.asked
    assert_equal ["releases"], releases.asked
  end

  # outfit-rb/builds v1.0.0 gathered rubies that earlier runs had built, so
  # its workflow calls no rubies.yml.
  def test_the_build_tools_of_a_release_that_gathered_its_rubies_is_the_one_its_other_calls_pin
    releases = releases_repository(workflow: <<~YAML)
      jobs:
        rubies:
          steps:
            - uses: actions/checkout@#{'9' * 40} # v7.0.1
              with:
                repository: outfit-rb/build-tools
                ref: #{COMMIT}
        issues:
          uses: outfit-rb/build-tools/.github/workflows/ruby-issues.yml@#{COMMIT}
          with:
            ref: #{COMMIT}
    YAML
    page = write("docs/page.md", region("android"))

    docs(tools(file: FILE), releases:).update([page])

    assert_includes File.read(page), "No terminal is there."
  end

  # What stays as it is, and what still follows the release, when the
  # release's build-tools can't be found: +why+ is what the run says.
  private def assert_only_the_lists_stay(why, tools:, releases:)
    kept = region("android", "- by hand\n")
    page = write("docs/page.md", "ruby-5.0.0-preview2.macos.tar.gz\n#{kept}")
    whole = write("docs/exceptions.md", "by hand\n")
    out = StringIO.new

    assert_equal ["outfit-rb/builds v0.4.0, Ruby 5.0.0"], docs(tools, releases:, out:).update([page], page: whole)
    assert_equal ["ruby-5.0.0.macos.tar.gz\n#{kept}", "by hand\n"], [File.read(page), File.read(whole)]
    assert_includes out.string, "::warning::The docs keep the lists of what the rubies fail, skip, or lack as they are, since the build-tools of outfit-rb/builds v0.4.0 can't be found: #{why}\n"
  end

  def test_a_release_whose_workflow_pins_no_one_build_tools_leaves_the_lists_and_updates_the_rest
    other = "f" * 40
    calls = [COMMIT, other].map { |commit| "    uses: outfit-rb/build-tools/.github/workflows/rubies.yml@#{commit}\n" }.join

    assert_only_the_lists_stay(".github/workflows/ci.yml calls its workflows at no commit", tools: tools(file: FILE), releases: releases_repository(workflow: "jobs: {}\n"))
    assert_only_the_lists_stay(".github/workflows/ci.yml calls its workflows at #{COMMIT} and #{other}", tools: tools(file: FILE), releases: releases_repository(workflow: calls))
  end

  # A rewrite of build-tools' history can take a commit away.
  def test_a_release_whose_build_tools_github_no_longer_has_leaves_the_lists_and_updates_the_rest
    gone = Repository.new({})
    def gone.get(*, **) = raise(GitHubAPI::NotFound, "GitHub's API answered 404 for GET /contents: {\n}")

    assert_only_the_lists_stay("GitHub's API answered 404 for GET /contents: {", tools: gone, releases: releases_repository)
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

    page = File.join(@folder, "docs", "exceptions.md")

    status = ReleaseDocs.main(["--message", message, "--page", page, RELEASES, MASTER, File.join(@folder, "docs")], stdin: StringIO.new(""), err:, api: -> (name) { repositories.fetch(name) })

    assert_equal 0, status, err.string
    assert_includes File.read(page), "## Android\n\nAndroid refuses"
    refute_equal region("android"), File.read(File.join(@folder, "docs", "page.md"))
    assert_includes File.read(message), "- outfit-rb/builds v0.4.0, Ruby 5.0.0\n"
  end

  # The page that a release gets whose build-tools has +text+ in the +form+
  # that .tools takes: its file of exceptions, or its alibis. The release
  # holds the rubies +words+.
  private def page_of(text, form: :file, words: %w[macos])
    path = File.join(@folder, "docs", "reference", "exceptions.md")
    docs(tools(form => text), releases: releases_repository(words:)).update([], page: path)
    File.read(path)
  end

  private def docs(tools, releases: releases_repository, out: StringIO.new)
    ReleaseDocs.new(releases: ReleaseDocs::Repository.new(name: RELEASES, github: releases), master: ReleaseDocs::Repository.new(name: MASTER, github: Repository.new({})),
      tools: ReleaseDocs::Repository.new(name: TOOLS, github: tools), cache: nil, out:)
  end

  # outfit-rb/builds, with one release, whose workflow calls rubies.yml.
  private def releases_repository(workflow: "    uses: outfit-rb/build-tools/.github/workflows/rubies.yml@#{COMMIT} # v0.30.0\n", encoding: "base64", words: %w[macos])
    assets = words.map { |word| { "name" => "ruby-5.0.0.#{word}.tar.gz", "browser_download_url" => "https://example.test/ruby" } }
    release = { "tag_name" => "v0.4.0", "draft" => false, "prerelease" => false, "assets" => assets }
    Repository.new(["releases", nil] => [release], ["contents/.github/workflows/ci.yml", "v0.4.0"] => content(workflow, encoding:))
  end

  # outfit-rb/build-tools at COMMIT, with the +alibis+ of its list, or, from
  # before them, the +file+ of exceptions, or, from before it, +lists+ in
  # its folder failing.
  private def tools(lists: {}, file: nil, alibis: nil)
    return Repository.new(["contents/tasks/ruby_spec", COMMIT] => [{ "name" => "allowed.yml" }], ["contents/.config/alibi/ruby-spec-allowed.kdl", COMMIT] => content(alibis)) if alibis
    return Repository.new(["contents/tasks/ruby_spec", COMMIT] => [{ "name" => "exceptions.yml" }], ["contents/tasks/ruby_spec/exceptions.yml", COMMIT] => content(file)) if file

    answers = {
      ["contents/tasks/ruby_spec", COMMIT] => [{ "name" => "failing" }],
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
