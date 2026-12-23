# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/pin_hold"

# Which releases the pin watch holds pins back from, from the moves
# reverted on trunk, and how inputs/upstreams.yml lists them.
class PinHoldTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  RUN = "https://github.com/outfit-rb/build-tools/actions/runs/1"

  def revert(name, version, run: RUN, sha: "a" * 40)
    PinHold::Revert.new(name:, version:, run:, revert: sha, moved: "c" * 40)
  end

  def test_a_reverted_move_ahead_of_its_pin_holds_the_pin_back
    holds = PinHold.holds({}, [revert("libffi", "3.7.3")], "libffi" => "3.7.2")

    assert_equal({ "libffi" => { "version" => "3.7.3", "run" => RUN, "revert" => "a" * 40 } }, holds)
  end

  # A revert whose release the pin has since reached or passed, as a move
  # to a newer release passes it, or a person's move back to it reaches
  # it, holds nothing, and neither does the hold the file had for it.
  def test_a_pin_that_reached_or_passed_the_reverted_release_is_not_held
    held = { "libffi" => { "version" => "3.7.3", "run" => RUN } }

    assert_empty PinHold.holds(held, [revert("libffi", "3.7.3")], "libffi" => "3.7.3")
    assert_empty PinHold.holds(held, [revert("libffi", "3.7.3")], "libffi" => "3.7.4")
  end

  def test_of_several_reverted_moves_the_newest_release_holds_the_pin
    reverts = [revert("libffi", "3.7.3"), revert("libffi", "3.7.5", sha: "b" * 40), revert("libffi", "3.7.4")]

    assert_equal "3.7.5", PinHold.holds({}, reverts, "libffi" => "3.7.2").dig("libffi", "version")
  end

  def test_a_hold_the_file_has_stays_while_its_release_is_ahead_of_the_pin
    held = { "openssl" => { "version" => "3.5.9", "run" => RUN } }

    assert_equal held, PinHold.holds(held, [], "openssl" => "3.5.8")
  end

  def test_an_upstream_the_watch_no_longer_has_is_not_held
    assert_empty PinHold.holds({}, [revert("rv-ruby", "20261201")], "libffi" => "3.7.2")
  end

  def test_a_snapshots_day_and_an_alpine_build_order_as_releases_do
    holds = PinHold.holds({}, [revert("ruby-master", "20261207"), revert("alpine-packages.xz", "5.8.6-r0")],
      "ruby-master" => "20261130", "alpine-packages.xz" => "5.8.0-r0")

    assert_equal %w[alpine-packages.xz ruby-master], holds.keys.sort
  end

  def test_the_list_is_written_whole_at_the_end_of_the_file_and_reads_back
    text = "watched: {}\n\n# The list.\nreverted:\n  zlib: {version: \"1.2.0\"}\n"
    holds = { "openssl" => { "version" => "3.5.9", "run" => RUN }, "libffi" => { "version" => "3.7.3", "revert" => "a" * 40 } }

    written = PinHold.render(text, holds)

    assert written.start_with?("watched: {}\n\n# The list.\nreverted:\n  libffi: {version: \"3.7.3\"")
    assert_equal holds, PinHold.listed(written)
    assert_equal "watched: {}\n\n# The list.\nreverted: {}\n", PinHold.render(written, {})
    assert_raises(PinWatch::Error) { PinHold.render("watched: {}\n", holds) }
  end

  # A hold in build-tools' own list is for a move reverted on build-tools'
  # trunk, so a calling repository's holds come from its own history
  # alone.
  def test_a_calling_repositorys_holds_come_from_its_history_alone
    Dir.mktmpdir do |folder|
      tools = File.join(folder, "tools")
      root = File.join(folder, "caller")
      [tools, root].each { |checkout| FileUtils.mkdir_p(File.join(checkout, "inputs")) }
      FileUtils.cp(File.join(ROOT, "inputs/sources.yml"), File.join(tools, "inputs"))
      FileUtils.cp(File.join(ROOT, "inputs/sources.yml"), File.join(root, "inputs"))
      text = File.read(File.join(ROOT, "inputs/upstreams.yml"))
      File.write(File.join(tools, "inputs/upstreams.yml"), PinHold.render(text, "libffi" => { "version" => "9.9.9", "run" => RUN }))
      [tools, root].each do |checkout|
        git = ["git", "-C", checkout, "-c", "user.name=Test", "-c", "user.email=test@example.com"]
        system(*git, "init", "--quiet", exception: true)
        system(*git, "add", ".", exception: true)
        system(*git, "commit", "--quiet", "-m", "chore: pin", exception: true)
      end

      assert_empty PinHold.read(root, tools:)
      assert_equal ["libffi"], PinHold.read(tools).keys, "build-tools' own list holds its own pins"
    end
  end

  # pin-watch.sh stops at the first task that fails, so a caller whose
  # pins lack an upstream of build-tools' list, as outfit-rb/builds-dev's
  # lack GMP, would otherwise hold nothing back and move nothing.
  def test_a_calling_repositorys_holds_are_read_without_an_upstream_whose_pins_it_lacks
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "inputs"))
      sources = YAML.safe_load_file(File.join(ROOT, "inputs/sources.yml")).except("gmp")
      File.write(File.join(root, "inputs/sources.yml"), sources.to_yaml)
      git = ["git", "-C", root, "-c", "user.name=Test", "-c", "user.email=test@example.com"]
      system(*git, "init", "--quiet", exception: true)
      system(*git, "add", ".", exception: true)
      system(*git, "commit", "--quiet", "-m", "chore: pin", exception: true)

      assert_empty PinHold.read(root, tools: ROOT)
    end
  end

  # A release of Ruby that failed may build with other patches, or with
  # another release of build-tools, so the calling repository's move of
  # either ends the hold, and a release that fails with the new ones is
  # held by the new revert.
  def test_a_held_ruby_is_tried_again_once_the_callers_patches_move
    calling_repository do |history|
      history.revert(history.move("ruby", "99.0.0"), run: "#{RUN}1")
      history.commit("fix: a change that moves nothing a ruby is built with")

      assert_equal "#{RUN}1", history.holds.dig("ruby", "run")

      history.commit("chore: move outfit-rb/patches", patches: "2" * 40)

      assert_empty history.holds

      history.revert(history.move("ruby", "99.0.0"), run: "#{RUN}2")

      assert_equal({ "version" => "99.0.0", "run" => "#{RUN}2" }, history.holds.fetch("ruby").slice("version", "run"))
    end
  end

  def test_a_held_ruby_is_tried_again_once_the_callers_pin_of_build_tools_moves
    calling_repository do |history|
      history.revert(history.move("ruby", "99.0.0"), run: RUN)

      assert_equal ["ruby"], history.holds.keys

      history.commit("chore: move outfit-rb/build-tools", tools: "2" * 40)

      assert_empty history.holds
    end
  end

  # The caller's pins that count are those of the move's commit, which CI
  # built, not those of the revert, which may follow a move of them.
  def test_patches_that_moved_before_the_revert_end_the_hold_of_ruby
    calling_repository do |history|
      moved = history.move("ruby", "99.0.0")
      history.commit("chore: move outfit-rb/patches", patches: "2" * 40)
      history.revert(moved, run: RUN)

      assert_empty history.holds
    end
  end

  def test_a_move_of_the_callers_patches_ends_no_other_upstreams_hold
    calling_repository do |history|
      history.revert(history.move("ruby", "99.0.0"), run: RUN)
      history.revert(history.move("libffi", "99.0.0"), run: RUN)
      history.commit("chore: move outfit-rb/patches", patches: "2" * 40)

      assert_equal ["libffi"], history.holds.keys
    end
  end

  # A caller that declares no patches builds with those of its release of
  # build-tools, and a submodule of its own that no call of rubies.yml
  # gives is none of what builds a ruby.
  def test_a_caller_that_declares_no_patches_holds_ruby_until_its_pin_of_build_tools_moves
    calling_repository(declares: nil) do |history|
      history.revert(history.move("ruby", "99.0.0"), run: RUN)
      history.commit("chore: move a submodule of the caller's own", patches: "2" * 40)

      assert_equal ["ruby"], history.holds.keys

      history.commit("chore: move outfit-rb/build-tools", tools: "2" * 40)

      assert_empty history.holds
    end
  end

  # The line pin-watch.sh reads each hold from, to keep its issue.
  def test_a_holds_line_gives_the_name_the_release_and_the_red_run_or_else_the_revert
    assert_equal "libffi\t3.7.3\t#{RUN}", PinHold.line("libffi", "version" => "3.7.3", "run" => RUN, "revert" => "a" * 40)
    assert_equal "libffi\t3.7.3\t#{'a' * 40}", PinHold.line("libffi", "version" => "3.7.3", "revert" => "a" * 40)
  end

  # A version no one can order, such as a snapshot's day with a letter
  # in it, is ahead of nothing.
  def test_a_reverted_release_that_is_no_version_holds_nothing
    assert_empty PinHold.holds({}, [revert("libffi", "not a version")], "libffi" => "3.7.2")
  end

  # Only a commit that carries the Pin-moved trailer moved a pin, so
  # the revert of any other commit holds nothing back.
  def test_a_revert_of_a_commit_that_moved_no_pin_is_no_hold
    Dir.mktmpdir do |folder|
      git = ["git", "-C", folder, "-c", "user.name=Test", "-c", "user.email=test@example.com"]
      commit = -> (*message) { system(*git, "commit", "--quiet", "--allow-empty", *message.flat_map { |paragraph| ["-m", paragraph] }, exception: true) }
      head = -> { IO.popen([*git, "rev-parse", "HEAD"], &:read).strip }
      system(*git, "init", "--quiet", exception: true)
      commit.call("fix: a change that moved no pin")
      unmoving = head.call
      commit.call("chore: move libffi to 3.7.3", "Pin-moved: libffi 3.7.3")
      moving = head.call
      commit.call("Revert \"fix: a change that moved no pin\"", "This reverts commit #{unmoving}.")
      commit.call("Revert \"chore: move libffi to 3.7.3\"", "This reverts commit #{moving}.", "Failed jobs, in #{RUN}:")

      reverts = PinHold.reverts(folder, "HEAD")

      assert_equal [["libffi", "3.7.3", RUN]], reverts.map { |each| [each.name, each.version, each.run] }
    end
  end

  def test_a_history_git_cannot_read_is_an_error
    error = assert_raises(PinWatch::Error) { PinHold.reverts(ROOT, "no-such-ref") }

    assert_match(/\Agit log failed: /, error.message)
  end

  def test_workflows_git_cannot_read_are_an_error
    error = assert_raises(PinWatch::Error) { CallerWorkflows.at(ROOT, "no-such-ref") }

    assert_match(/\Agit ls-tree failed: /, error.message)
  end

  # The task rewrites the list in the checkout it is in, so it runs on a
  # folder of its own. The hold of the release the pin has passed goes,
  # and the hold of one ahead of it stays.
  def test_the_command_rewrites_the_list_and_prints_each_hold
    Dir.mktmpdir do |folder|
      FileUtils.mkdir_p(File.join(folder, "inputs"))
      FileUtils.cp(File.join(ROOT, "inputs/sources.yml"), File.join(folder, "inputs"))
      path = File.join(folder, "inputs/upstreams.yml")
      File.write(path, PinHold.render(File.read(File.join(ROOT, "inputs/upstreams.yml")),
        "libffi" => { "version" => "9.9.9", "run" => RUN }, "zlib" => { "version" => "0.0.1", "run" => RUN }))
      git = ["git", "-C", folder, "-c", "user.name=Test", "-c", "user.email=test@example.com"]
      system(*git, "init", "--quiet", exception: true)
      system(*git, "add", ".", exception: true)
      system(*git, "commit", "--quiet", "-m", "chore: pin", exception: true)
      out = StringIO.new

      PinHold.main([], tools: folder, out:)

      assert_equal ["libffi"], PinHold.listed(File.read(path)).keys
      assert_equal "libffi\t9.9.9\t#{RUN}\n", out.string
    end
  end

  def test_runtime_upstreams_yml_ends_with_its_reverted_list
    text = File.read(File.join(ROOT, "inputs/upstreams.yml"))

    assert_equal text, PinHold.render(text, PinHold.listed(text))
  end

  # A calling repository's history, whose call of rubies.yml pins
  # build-tools at a commit and gives its submodule +declares+ as patches.
  class CallingRepository
    def initialize(root, declares:)
      @root = root
      @declares = declares
      @tools = "1" * 40
      git("init", "--quiet")
      FileUtils.mkdir_p(File.join(root, "inputs"))
      FileUtils.cp(File.join(ROOT, "inputs/sources.yml"), File.join(root, "inputs"))
      git("add", "inputs")
      commit("chore: start", patches: "1" * 40)
    end

    # Commits what the pins move to, when given, and returns the commit.
    def commit(message, tools: @tools, patches: nil)
      @tools = tools
      workflow = File.join(@root, ".github/workflows/ci.yml")
      FileUtils.mkdir_p(File.dirname(workflow))
      File.write(workflow, <<~YAML)
        jobs:
          rubies:
            uses: outfit-rb/build-tools/.github/workflows/rubies.yml@#{@tools} # v0.1.0
            #{@declares ? "with: {patches: #{@declares}}" : 'with: {}'}
      YAML
      git("add", ".github")
      git("update-index", "--add", "--cacheinfo", "160000,#{patches},patches") if patches
      git("commit", "--quiet", "--allow-empty", "-m", message)
      IO.popen(["git", "-C", @root, "rev-parse", "HEAD"], &:read).strip
    end

    # The pin watch's commit of a move, which the revert takes back with
    # no change to the pin that the holds read.
    def move(name, version) = commit("chore: move #{name}\n\nPin-moved: #{name} #{version}")

    def revert(moved, run:) = commit("Revert it\n\nThis reverts commit #{moved}.\n\nFailed jobs, in #{run}:")

    def holds = PinHold.read(@root, tools: ROOT)

    private def git(*)
      system("git", "-C", @root, "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "-c", "core.autocrlf=false", *, exception: true)
    end
  end

  private def calling_repository(declares: "patches")
    Dir.mktmpdir { |root| yield CallingRepository.new(root, declares:) }
  end
end
