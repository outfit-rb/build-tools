# frozen_string_literal: true

require "stringio"
require_relative "test_helper"
require_relative "../tasks/ruby_spec"

# Reading what MSpec found in each directory of ruby/spec, and judging it
# against the failures a platform's list explains.
class RubySpecTest < Minitest::Test
  # What MSpec's YAML formatter (-f yaml) writes, as the spec/mspec of a
  # Ruby tarball writes it, for two examples that failed, one of them
  # again in its after :each, and one that raised.
  NOTHING_FAILED = "---\nexceptions:\ntime: 1.5\nfiles: 13\nexamples: 34\nexpectations: 35\nfailures: 0\nerrors: 0\ntagged: 0\n"

  YAML_RESULTS = <<~YAML
    ---
    exceptions:
    - "Process.kill signals the process group if the PID is zero FAILED\\nExpected exit status is 0 but actual is 1\\n/spec/core/process/kill_spec.rb:68"
    - "An exception occurred during: after :each\\nProcess.kill signals the process group if the PID is zero FAILED\\nExpected exit status is 0\\n"
    - "File.lchmod changes the mode ERROR\\nNotImplementedError: lchmod() function is unimplemented on this machine\\n"
    time: 23.4
    files: 2159
    examples: 23933
    expectations: 242198
    failures: 2
    errors: 1
    tagged: 0
  YAML

  def test_reads_the_counts_and_each_example_that_failed_once
    result = RubySpec::Result.parse("core", YAML_RESULTS)

    assert_equal ["core", 2159, 23_933, 2, 1], [result.directory, result.files, result.examples, result.failures, result.errors]
    assert_equal ["core: File.lchmod changes the mode", "core: Process.kill signals the process group if the PID is zero"], result.failed
  end

  def test_results_with_nothing_failed
    result = RubySpec::Result.parse("security", "---\nexceptions:\ntime: 1.5\nfiles: 13\nexamples: 34\nexpectations: 35\nfailures: 0\nerrors: 0\ntagged: 0\n")

    assert_empty result.failed
    assert_equal 34, result.examples
  end

  # MSpec writes each exception with String#inspect, which escapes a #
  # before {, $, or @ as \#, an escape YAML doesn't have.
  def test_reads_an_exception_whose_message_holds_ruby_interpolation
    text = YAML_RESULTS.sub("Expected exit status is 0 but actual is 1", "expected \\\#{x} and \\\#$y")
    result = RubySpec::Result.parse("core", text)

    assert_includes result.failed, "core: Process.kill signals the process group if the PID is zero"
  end

  def test_results_that_are_no_yaml_are_an_error
    assert_raises(RubySpec::Error) { RubySpec::Result.parse("core", "---\nexceptions:\n- \"unterminated\n") }
  end

  def test_no_results_is_an_error
    assert_raises(RubySpec::NoResults) { RubySpec::Result.parse("core", "") }
    assert_raises(RubySpec::NoResults) { RubySpec::Result.parse("core", "--- {}\n") }
  end

  # Results that are no YAML are a different outcome from none: MSpec
  # wrote something, and a quarantine of a launch that wrote none
  # (RubySpec::PhoneFailures::QUARANTINED) must not reach them.
  def test_results_that_are_no_yaml_are_not_no_results
    error = assert_raises(RubySpec::Error) { RubySpec::Result.parse("core", "---\nexceptions:\n- \"unterminated\n") }

    refute_kind_of RubySpec::NoResults, error
  end

  # Every failure needs a reason in the platform's list; a listed
  # failure that passes is only a warning, since whether one fails can
  # depend on the computer that runs it as well as the ruby.
  def test_a_failure_the_list_does_not_explain_is_a_problem
    failed = ["core: Process.kill signals the process group if the PID is zero", "core: File.lchmod changes the mode"]
    listed = { "core: File.lchmod changes the mode" => "musl has no lchmod", "core: Dir.home works" => "no home" }
    judged = RubySpec.judge(failed, listed)

    assert_equal ["core: Process.kill signals the process group if the PID is zero"], judged.unexplained
    assert_equal ["core: Dir.home works"], judged.passing
  end

  def test_the_report_gives_each_directorys_counts_and_each_problem
    results = [RubySpec::Result.parse("core", YAML_RESULTS)]
    out = StringIO.new

    status = RubySpec.report("x86_64-linux", results, { "core: File.lchmod changes the mode" => "musl has no lchmod", "core: Dir.home works" => "no home" }, out:)

    assert_equal 1, status
    assert_equal <<~TEXT, out.string
      ruby/spec on the x86_64-linux ruby:
        core: 2159 files, 23933 examples, 2 failures, 1 errors
      ::warning::listed as failing on x86_64-linux, and passed: core: Dir.home works
      ::error::failed on x86_64-linux, with no reason in RubySpec::FAILING: core: Process.kill signals the process group if the PID is zero
          Process.kill signals the process group if the PID is zero FAILED
          Expected exit status is 0 but actual is 1
          /spec/core/process/kill_spec.rb:68

          An exception occurred during: after :each
          Process.kill signals the process group if the PID is zero FAILED
          Expected exit status is 0
    TEXT
  end

  # A directory MSpec wrote no results for fails with what went wrong.
  def test_the_report_says_why_a_directory_has_no_results
    result = RubySpec::Result.unreadable("optional", RubySpec::Error.new("MSpec wrote no results for optional"))
    out = StringIO.new

    assert_equal 1, RubySpec.report("x64-mingw-ucrt", [result], {}, out:)
    assert_includes out.string, <<~TEXT
      ::error::failed on x64-mingw-ucrt, with no reason in RubySpec::FAILING: optional: MSpec's run
          MSpec wrote no results for optional
    TEXT
  end

  # A quarantined directory is a warning that names its issue, and gives
  # what the launch left, as a failure does; the job passes when nothing
  # else failed.
  def test_the_report_warns_of_a_quarantined_directory_with_its_issue_and_passes
    quarantine = RubySpec::PhoneFailures::Quarantine.new(issue: "outfit-rb/build-tools#76", reason: "the cause isn't known")
    result = RubySpec::Result.quarantined("library", RubySpec::NoResults.new("MSpec wrote no results for library\n\nits output ended"), quarantine)
    out = StringIO.new

    assert_equal 0, RubySpec.report("ios", [result, RubySpec::Result.parse("core", NOTHING_FAILED)], {}, out:)
    assert_equal <<~TEXT, out.string
      ruby/spec on the ios ruby:
        library: 0 files, 0 examples, 0 failures, 0 errors
        core: 13 files, 34 examples, 0 failures, 0 errors
      ::warning::library ended without results on ios, and wasn't judged (outfit-rb/build-tools#76): the cause isn't known
          MSpec wrote no results for library

          its output ended
    TEXT
  end

  def test_a_failure_beside_a_quarantined_directory_still_fails
    quarantine = RubySpec::PhoneFailures::Quarantine.new(issue: "outfit-rb/build-tools#76", reason: "unknown")
    quarantined = RubySpec::Result.quarantined("library", RubySpec::NoResults.new("none"), quarantine)

    assert_equal 1, RubySpec.report("ios", [quarantined, RubySpec::Result.parse("core", YAML_RESULTS)], {}, out: StringIO.new)
  end

  def test_a_report_with_every_failure_explained_passes
    status = RubySpec.report("x86_64-linux", [RubySpec::Result.parse("core", YAML_RESULTS)],
      { "core: File.lchmod changes the mode" => "a", "core: Process.kill signals the process group if the PID is zero" => "b" }, out: StringIO.new)

    assert_equal 0, status
  end

  # A UNIX socket's path holds at most 104 bytes on macOS and 108 on
  # Linux, and MSpec makes sockets in its temporary folder, so that
  # folder is under /tmp where the computer has one to write in. On
  # Windows, Ruby calls /tmp writable, and its real path is C:/tmp, which
  # MSpec refuses as not under /tmp, so it is the system's temporary
  # folder there, as on a computer with no /tmp to write in.
  def test_mspec_writes_its_temporary_files_where_a_socket_path_stays_short
    assert_equal "/tmp", RubySpec.temporary_base(tmp: "/tmp", writable: true, windows: false, system: "/var/folders/xy/T")
    assert_equal "/var/folders/xy/T", RubySpec.temporary_base(tmp: "/tmp", writable: false, windows: false, system: "/var/folders/xy/T")
    assert_equal "C:/Users/runner/AppData/Local/Temp",
      RubySpec.temporary_base(tmp: "/tmp", writable: true, windows: true, system: "C:/Users/runner/AppData/Local/Temp")
  end

  # Fixtures start the Ruby under test as RUBY_EXE with RUBY_FLAGS, which
  # mspec-run sets only from a target that ruby/spec's default.mspec
  # doesn't give.
  def test_mspec_run_gets_the_ruby_under_test_and_its_temporary_folder
    assert_equal({ "RUBY_EXE" => "/r/bin/ruby", "RUBY_FLAGS" => "", "SPEC_TEMP_DIR" => "/tmp/rs1/core" },
      RubySpec.environment("/r/bin/ruby", File.join("/tmp/rs1", "core")))
  end

  # The check runs a platform's default ruby, or its opt-in ruby, from
  # the archive the build left in tmp/ruby.
  def test_the_ruby_under_test_is_the_default_or_the_opt_in_ruby_from_its_archive
    Dir.mktmpdir do |root|
      sources = { "ruby" => { "version" => "4.1.0" } }
      %w[x86_64_linux x86_64_linux_optin].each do |word|
        FileUtils.mkdir_p(File.join(root, "pack", "ruby-#{word}", "bin"))
        File.write(File.join(root, "pack", "ruby-#{word}", "bin", "ruby"), word)
        FileUtils.mkdir_p(File.join(root, "tmp", "ruby"))
        Outfit::Archive.pack(File.join(root, "pack", "ruby-#{word}"), to: File.join(root, "tmp", "ruby", "ruby-4.1.0.#{word}.tar.gz"))
      end

      default = RubySpec.program("x86_64-linux", sources, root:, work: File.join(root, "work"))
      opt_in = RubySpec.program("x86_64-linux", sources, root:, work: File.join(root, "work-optin"), opt_in: true)

      assert_equal %w[x86_64_linux x86_64_linux_optin], [File.read(default), File.read(opt_in)]
    end
  end

  # A Windows ruby's program is bin/ruby.exe, on whichever computer the
  # check unpacks it.
  def test_the_program_of_a_windows_ruby_is_ruby_exe
    Dir.mktmpdir do |root|
      sources = { "ruby" => { "version" => "4.1.0" } }
      FileUtils.mkdir_p(File.join(root, "pack", "ruby-x86_64_windows", "bin"))
      File.write(File.join(root, "pack", "ruby-x86_64_windows", "bin", "ruby.exe"), "x86_64_windows")
      FileUtils.mkdir_p(File.join(root, "tmp", "ruby"))
      Outfit::Archive.pack(File.join(root, "pack", "ruby-x86_64_windows"), to: File.join(root, "tmp", "ruby", "ruby-4.1.0.x86_64_windows.tar.gz"))

      program = RubySpec.program("x64-mingw-ucrt", sources, root:, work: File.join(root, "work"))

      assert_equal "x86_64_windows", File.read(program)
    end
  end

  # Each directory runs in an mspec-run of its own, from ruby/spec's
  # folder, with MSpec beside it, which writes its results as YAML.
  def test_the_ruby_under_test_runs_mspec_on_one_directory
    assert_equal ["../mspec/bin/mspec-run", "-B", "default.mspec", "-f", "yaml", "-o", "/w/core.yml", "core"],
      RubySpec.arguments("core", "/w/core.yml")
  end

  def test_every_directory_of_ruby_spec_runs
    assert_equal %w[command_line core language library optional security], RubySpec::DIRECTORIES.sort
  end

  # Each platform's list names only directories that run, and gives each
  # failure a reason.
  def test_every_listed_failure_has_a_reason
    RubySpec::FAILING.each do |platform, failing|
      assert_includes [*Outfit::Platform.names, *RubySpec::Phone::PLATFORMS], platform
      failing.each do |example, reason|
        assert_includes RubySpec::DIRECTORIES, example[/\A\w+(?=: )/], example
        refute_empty reason.to_s.strip, example
      end
    end
  end
end
