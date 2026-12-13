# frozen_string_literal: true

require "rbconfig"
require_relative "test_helper"
require "outfit/command"

# How Outfit::Command runs one of the tools a build hands its work to,
# with Ruby itself as the tool, since every computer that runs the tests
# has it.
class CommandTest < Minitest::Test
  parallelize_me!

  INSTALL = "Install the tool."

  def ruby(*arguments)
    [RbConfig.ruby, *arguments]
  end

  def test_run_returns_the_output_and_the_errors_together
    output = Outfit::Command.run(*ruby("-e", "$stdout.puts 'out'; $stderr.puts 'err'"), install: INSTALL)

    assert_equal %w[err out], output.lines(chomp: true).sort
  end

  def test_run_adds_env_to_the_environment
    output = Outfit::Command.run(*ruby("-e", "print ENV.fetch('OUTFIT_COMMAND_TEST')"), env: { "OUTFIT_COMMAND_TEST" => "set" }, install: INSTALL)

    assert_equal "set", output
  end

  def test_run_runs_in_the_folder_chdir_names
    Dir.mktmpdir do |dir|
      output = Outfit::Command.run(*ruby("-e", "print Dir.pwd"), chdir: dir, install: INSTALL)

      assert_equal File.realpath(dir), File.realpath(output)
    end
  end

  def test_run_gives_the_command_the_file_input_names_on_its_standard_input
    Dir.mktmpdir do |dir|
      input = File.join(dir, "input")
      File.binwrite(input, "bytes")

      assert_equal "BYTES", Outfit::Command.run(*ruby("-e", "print $stdin.read.upcase"), input:, install: INSTALL)
    end
  end

  def test_run_gives_a_command_with_no_input_an_empty_standard_input
    assert_equal "[]", Outfit::Command.run(*ruby("-e", "print $stdin.each_line.to_a.inspect"), install: INSTALL)
  end

  def test_a_command_that_fails_raises_with_its_own_output
    error = assert_raises(Outfit::Error) { Outfit::Command.run(*ruby("-e", "puts 'it broke'; exit 3"), install: INSTALL) }

    assert_match(/\Aruby(\.exe)? failed \(.*3\):\nit broke\z/, error.message)
  end

  def test_a_command_that_is_missing_raises_with_how_to_install_it
    error = assert_raises(Outfit::Error) { Outfit::Command.run("outfit-no-such-tool", install: INSTALL) }

    assert_match(/\ACould not run outfit-no-such-tool \(.+\)\. #{INSTALL}\z/, error.message)
  end

  def test_read_returns_only_the_output_as_bytes
    output = Outfit::Command.read(*ruby("-e", "$stdout.binmode; $stdout.write \"a\\xFFb\"; $stderr.puts 'err'"), install: INSTALL)

    assert_equal "a\xFFb".b, output
    assert_equal Encoding::BINARY, output.encoding
  end

  def test_read_runs_in_the_folder_chdir_names
    Dir.mktmpdir do |dir|
      output = Outfit::Command.read(*ruby("-e", "print Dir.pwd"), chdir: dir, install: INSTALL)

      assert_equal File.realpath(dir), File.realpath(output)
    end
  end

  def test_read_runs_in_the_current_folder_when_chdir_names_none
    assert_equal File.realpath(Dir.pwd), File.realpath(Outfit::Command.read(*ruby("-e", "print Dir.pwd"), install: INSTALL))
  end

  def test_read_gives_the_command_the_file_input_names_on_its_standard_input
    Dir.mktmpdir do |dir|
      input = File.join(dir, "input")
      File.binwrite(input, "bytes")

      assert_equal "BYTES", Outfit::Command.read(*ruby("-e", "print $stdin.read.upcase"), input:, install: INSTALL)
    end
  end

  def test_read_gives_a_command_with_no_input_an_empty_standard_input
    assert_equal "[]", Outfit::Command.read(*ruby("-e", "print $stdin.each_line.to_a.inspect"), install: INSTALL)
  end

  # A tool writes in the encoding of its console, which need not be
  # UTF-8, so the bytes that are not become U+FFFD.
  def test_a_command_that_fails_raises_with_its_errors_as_text
    script = "$stderr.binmode; $stderr.write \"bad \\xFF byte\\n\"; exit 1"
    error = assert_raises(Outfit::Error) { Outfit::Command.read(*ruby("-e", script), install: INSTALL) }

    assert_match(/\Aruby(\.exe)? failed \(.*1\):\nbad \u{FFFD} byte\z/, error.message)
  end

  def test_read_of_a_command_that_is_missing_raises_with_how_to_install_it
    error = assert_raises(Outfit::Error) { Outfit::Command.read("outfit-no-such-tool", install: INSTALL) }

    assert_match(/\ACould not run outfit-no-such-tool \(.+\)\. #{INSTALL}\z/, error.message)
  end

  def test_missing_says_only_what_could_not_run_when_there_is_nothing_to_install
    error = Outfit::Command.missing(["/usr/bin/tool", "--flag"], Errno::ENOENT.new("tool"))

    assert_instance_of Outfit::Error, error
    assert_equal "Could not run tool (No such file or directory - tool).", error.message
  end
end
