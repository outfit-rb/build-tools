# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/pin_hold"

# Which releases the pin watch holds pins back from, from the moves
# reverted on trunk, and how inputs/upstreams.yml lists them.
class PinHoldTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  RUN = "https://github.com/outfit-rb/build-tools/actions/runs/1"

  def revert(name, version, run: RUN, sha: "a" * 40)
    PinHold::Revert.new(name:, version:, run:, revert: sha)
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

  # The line pin-watch.sh reads each hold from, to keep its issue.
  def test_a_holds_line_gives_the_name_the_release_and_the_red_run_or_else_the_revert
    assert_equal "libffi\t3.7.3\t#{RUN}", PinHold.line("libffi", "version" => "3.7.3", "run" => RUN, "revert" => "a" * 40)
    assert_equal "libffi\t3.7.3\t#{'a' * 40}", PinHold.line("libffi", "version" => "3.7.3", "revert" => "a" * 40)
  end

  def test_runtime_upstreams_yml_ends_with_its_reverted_list
    text = File.read(File.join(ROOT, "inputs/upstreams.yml"))

    assert_equal text, PinHold.render(text, PinHold.listed(text))
  end
end
