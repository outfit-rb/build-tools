# frozen_string_literal: true

require "json"
require "open3"
require "tmpdir"
require_relative "test_helper"

# .github/scripts/pin-watch.sh's issues for held pins, run as pins.yml
# runs it, in a folder with the calling repository checked out in
# .caller from a repository on this computer. Bash functions stand in for
# the tasks and for gh, so that no task moves a pin and nothing asks
# GitHub.
class PinWatchScriptTest < Minitest::Test
  SCRIPT = File.expand_path("../.github/scripts/pin-watch.sh", __dir__)
  RUNS = "https://github.com/outfit-rb/builds/actions/runs"
  REVERT = "b" * 40

  # What each stand-in does: the tasks print the holds, and gh lists the
  # issues the test gives, and keeps the title and body of each new one.
  STUBS = <<~SH
    ruby() {
      case "$1 ${2:-}" in
      "tasks/pin_hold.rb list") cat "$STUBS/holds" ;;
      esac
    }
    gh() {
      case "$1 $2" in
      "issue list") cat "$STUBS/issues.json" ;;
      "run view") echo "the log" ;;
      "issue create")
        while [ $# -gt 1 ]; do
          case "$1" in
          --title) echo "$2" >>"$STUBS/created" ;;
          --body-file) cat "$2" >>"$STUBS/bodies" ;;
          esac
          shift
        done
        ;;
      esac
    }
  SH

  def test_a_pin_held_back_again_gets_an_issue_of_its_own
    holds = [
      ["ruby", "9.1.1", "#{RUNS}/1"],
      ["libffi", "3.8.0", "#{RUNS}/2"],
      ["zlib", "1.4.0", "#{RUNS}/3"],
      ["openssl", "3.9.0", REVERT],
      ["gmp", "7.0.0", "#{RUNS}/4"],
    ]
    issues = [
      issue("ruby 9.1.1", "CLOSED", "The red run: #{RUNS}/12"),
      issue("libffi 3.8.0", "CLOSED", "The red run: #{RUNS}/2\r\n\r\nThe end of each failed step's log:"),
      issue("zlib 1.4.0", "OPEN", "The red run: #{RUNS}/99"),
      issue("openssl 3.9.0", "CLOSED", "The revert names no red run: https://github.com/outfit-rb/builds/commit/#{REVERT}"),
    ]

    created, bodies = watch(holds, issues)

    assert_equal ["Pin held back: ruby 9.1.1", "Pin held back: gmp 7.0.0"], created
    assert_includes bodies, "holds the pin back from 9.1.1 until ruby has a newer one, or this repository's submodule of outfit-rb/patches or its pin of outfit-rb/build-tools moves ("
    assert_includes bodies, "holds the pin back from 7.0.0 until gmp has a newer one ("
  end

  private def issue(held, state, body)
    { "number" => 1, "title" => "Pin held back: #{held}", "state" => state, "body" => "The pin watch moved it.\n\n#{body}\n" }
  end

  # Runs the script on +holds+ with +issues+ already in the repository,
  # and returns the titles and the bodies of the issues it opened.
  private def watch(holds, issues)
    Dir.mktmpdir("pin-watch") do |root|
      clone_caller(root)
      File.write(File.join(root, "stubs.sh"), STUBS)
      File.write(File.join(root, "holds"), holds.map { |hold| "#{hold.join("\t")}\n" }.join)
      File.write(File.join(root, "issues.json"), JSON.generate(issues))
      env = {
        "BASH_ENV" => File.join(root, "stubs.sh"),
        "STUBS" => root,
        "GITHUB_REPOSITORY" => "outfit-rb/builds",
        "GITHUB_SERVER_URL" => "https://github.com",
        "GITHUB_STEP_SUMMARY" => nil,
        "PIN_WATCH_CALLER" => ".caller",
        "PIN_WATCH_CHANGELOG" => nil,
        "PIN_WATCH_LEAVE" => "ruby-master",
        "PIN_WATCH_PUSH" => nil,
      }

      out, err, status = Open3.capture3(env, "bash", SCRIPT, chdir: root)

      assert_predicate status, :success?, "#{out}#{err}"
      [read(root, "created").lines(chomp: true), read(root, "bodies")]
    end
  end

  private def clone_caller(root)
    work = File.join(root, "work")
    git(root, "init", "--quiet", "--initial-branch=trunk", work)
    git(work, "commit", "--quiet", "--allow-empty", "-m", "chore: start")
    git(root, "clone", "--quiet", work, File.join(root, ".caller"))
  end

  private def git(folder, *) = system("git", "-C", folder, "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", *, exception: true)

  private def read(root, name)
    path = File.join(root, name)
    File.exist?(path) ? File.read(path) : ""
  end
end
