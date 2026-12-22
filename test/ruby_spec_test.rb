# frozen_string_literal: true

require "stringio"
require_relative "test_helper"
require_relative "../tasks/ruby_spec"

# Reading what MSpec found in each directory of ruby/spec, and judging it
# against the failures a platform's list explains.
class RubySpecTest < Minitest::Test
  def setup
    @folder = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@folder)
  end

  # What MSpec's YAML formatter (-f yaml) writes, as the spec/mspec of a
  # Ruby tarball writes it, for two examples that failed, one of them
  # again in its after :each, and one that raised.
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

  # MSpec's exceptions that name no example, as a failure in a hook can,
  # are in no list of failing examples.
  def test_an_exception_with_no_failed_example_names_none
    result = RubySpec::Result.parse("core", "---\nexceptions:\n- \"An exception occurred during: before :all\\nboom\\n\"\nfiles: 1\nexamples: 1\nfailures: 0\nerrors: 1\n")

    assert_empty result.failed
    assert_equal 1, result.errors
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
    assert_raises(RubySpec::Error) { RubySpec::Result.parse("core", "") }
    assert_raises(RubySpec::Error) { RubySpec::Result.parse("core", "--- {}\n") }
  end

  LISTED = { "core: File.lchmod changes the mode" => "musl has no lchmod", "core: Dir.home works" => "no home" }.freeze

  # Every failure needs a reason in the platform's list, and an example
  # the list holds that didn't fail makes the list out of date.
  def test_a_failure_not_listed_and_a_listed_example_that_didnt_fail_are_told_apart
    judged = RubySpec.judge([RubySpec::Result.parse("core", YAML_RESULTS)], LISTED)

    assert_equal ["core: Process.kill signals the process group if the PID is zero"], judged.unexplained
    assert_equal ["core: Dir.home works"], judged.unfailed
  end

  # A directory that left no results ran none of its examples to the end,
  # so its failed run is the one problem, not each example listed for it.
  def test_a_listed_example_of_a_directory_with_no_results_is_no_problem_of_its_own
    judged = RubySpec.judge([RubySpec::Result.unreadable("core", RubySpec::Error.new("MSpec wrote no results for core"))], LISTED)

    assert_equal ["core: MSpec's run"], judged.unexplained
    assert_empty judged.unfailed
  end

  def test_the_report_gives_each_directorys_counts_and_each_problem
    out = StringIO.new

    status = RubySpec.report("x86_64-linux", [RubySpec::Result.parse("core", YAML_RESULTS)], LISTED, record: File.join(@folder, "lists", "x86_64-linux.txt"), out:)

    assert_equal 1, status
    assert_equal <<~TEXT, out.string
      ruby/spec on the x86_64-linux ruby:
        core: 2159 files, 23933 examples, 2 failures, 1 errors
      ::warning::listed in tasks/ruby_spec/failing as failing on x86_64-linux, and didn't fail, or ruby/spec no longer has it: core: Dir.home works
      ::error::failed on x86_64-linux, with no reason in tasks/ruby_spec/failing: core: Process.kill signals the process group if the PID is zero
          Process.kill signals the process group if the PID is zero FAILED
          Expected exit status is 0 but actual is 1
          /spec/core/process/kill_spec.rb:68

          An exception occurred during: after :each
          Process.kill signals the process group if the PID is zero FAILED
          Expected exit status is 0
    TEXT
  end

  # Ruby's tarball brings its specs, so a new release of Ruby can fix,
  # rename, or remove a listed example. The ruby has no fault, and its
  # release waits for nobody to edit the list.
  def test_a_listed_example_that_passes_or_that_ruby_spec_no_longer_has_doesnt_fail_the_check
    nothing_failed = RubySpec::Result.parse("core", "---\nexceptions:\nfiles: 13\nexamples: 34\nfailures: 0\nerrors: 0\n")

    out = StringIO.new

    record = File.join(@folder, "lists", "ios.txt")
    found = "listed in tasks/ruby_spec/failing as failing on ios, and didn't fail, or ruby/spec no longer has it: core: Dir.home works\n"

    2.times { assert_equal 0, RubySpec.report("ios", [nothing_failed], { "core: Dir.home works" => "no home" }, record:, out:) }

    assert_includes out.string, "::warning::#{found}"
    assert_equal found * 2, File.read(record), "the check of each device adds to the record"
  end

  # A directory MSpec wrote no results for fails with what went wrong.
  def test_the_report_says_why_a_directory_has_no_results
    result = RubySpec::Result.unreadable("optional", RubySpec::Error.new("MSpec wrote no results for optional"))
    out = StringIO.new

    assert_equal 1, RubySpec.report("x64-mingw-ucrt", [result], {}, record: File.join(@folder, "none"), out:)
    assert_includes out.string, <<~TEXT
      ::error::failed on x64-mingw-ucrt, with no reason in tasks/ruby_spec/failing: optional: MSpec's run
          MSpec wrote no results for optional
    TEXT
  end

  # A record left by an earlier check would tell of a list since put right.
  def test_a_check_starts_with_no_record_of_an_earlier_one
    record = RubySpec.record("ios", @folder)
    FileUtils.mkdir_p(File.dirname(record))
    File.write(record, "old\n")

    RubySpec.command(%w[ios], root: @folder, main: -> (*, **) { 0 }, holds_more: -> (_) { false })

    refute_path_exists record
  end

  def test_a_report_with_every_failure_explained_passes
    status = RubySpec.report("x86_64-linux", [RubySpec::Result.parse("core", YAML_RESULTS)],
      { "core: File.lchmod changes the mode" => "a", "core: Process.kill signals the process group if the PID is zero" => "b" }, record: File.join(@folder, "none"), out: StringIO.new)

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
      sources = { "ruby" => { "version" => "4.0.0" } }
      %w[x86_64_linux x86_64_linux_optin].each do |word|
        FileUtils.mkdir_p(File.join(root, "pack", "ruby-#{word}", "bin"))
        File.write(File.join(root, "pack", "ruby-#{word}", "bin", "ruby"), word)
        FileUtils.mkdir_p(File.join(root, "tmp", "ruby"))
        Outfit::Archive.pack(File.join(root, "pack", "ruby-#{word}"), to: File.join(root, "tmp", "ruby", "ruby-4.0.0.#{word}.tar.gz"))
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
      sources = { "ruby" => { "version" => "4.0.0" } }
      FileUtils.mkdir_p(File.join(root, "pack", "ruby-x86_64_windows", "bin"))
      File.write(File.join(root, "pack", "ruby-x86_64_windows", "bin", "ruby.exe"), "x86_64_windows")
      FileUtils.mkdir_p(File.join(root, "tmp", "ruby"))
      Outfit::Archive.pack(File.join(root, "pack", "ruby-x86_64_windows"), to: File.join(root, "tmp", "ruby", "ruby-4.0.0.x86_64_windows.tar.gz"))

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

  # The check unpacks the ruby and the specs of Ruby's tarball, and starts
  # MSpec on each directory with the ruby, from the specs' folder. A
  # directory whose MSpec left no results is a failed run, which the
  # report says.
  def test_every_directory_runs_with_the_unpacked_ruby_from_the_unpacked_specs
    Dir.mktmpdir do |root|
      stage_ruby(root)
      launches = []
      launch = lambda do |env, ruby, *arguments, chdir:|
        launches << { env:, ruby:, chdir:, specs: Dir.children(chdir), mspec: Dir.children(File.join(chdir, "..", "mspec")) }
        output = arguments[arguments.index("-o") + 1]
        File.write(output, "---\nexceptions:\ntime: 1.5\nfiles: 3\nexamples: 34\nfailures: 0\nerrors: 0\n") unless arguments.last == "optional"
        true
      end

      results = RubySpec.run("x86_64-linux", root:, work: File.join(root, "work"), downloads: Tarballs.new(File.join(root, "ruby-4.0.0.tar.gz")), launch:)

      assert_equal RubySpec::DIRECTORIES, results.map(&:directory)
      assert_equal RubySpec::DIRECTORIES, launches.map { |each| each.fetch(:env).fetch("SPEC_TEMP_DIR").split(%r{[/\\]}).last }
      assert_equal [File.join(root, "work", "ruby", "ruby-x86_64_linux", "bin", "ruby")], launches.map { |each| each.fetch(:ruby) }.uniq
      assert_equal [File.join(root, "work", "source", "ruby-4.0.0", "spec", "ruby")], launches.map { |each| each.fetch(:chdir) }.uniq
      assert_equal [[%w[default.mspec], %w[README]]], launches.map { |each| each.values_at(:specs, :mspec) }.uniq
      assert_equal ([34] * 5) + [0], results.map(&:examples)
      assert_equal ["optional: MSpec's run"], results.last.failed
      assert_equal "MSpec wrote no results for optional", results.last.messages.fetch("optional: MSpec's run")
    end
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

  # Stands in for the DownloadCache, which answers every URL with one
  # file.
  Tarballs = Struct.new(:path) do
    def fetch(_url, _sha256) = path
  end

  # The archive of an x86_64-linux ruby in root/tmp/ruby, and in root a
  # Ruby tarball, with ruby/spec and MSpec, and inputs/sources.yml that
  # pins it.
  private def stage_ruby(root)
    FileUtils.mkdir_p([
      File.join(root, "pack", "ruby-x86_64_linux", "bin"),
      File.join(root, "tmp", "ruby"),
      File.join(root, "inputs"),
      File.join(root, "pack", "ruby-4.0.0", "spec", "ruby"),
      File.join(root, "pack", "ruby-4.0.0", "spec", "mspec"),
])
    File.write(File.join(root, "pack", "ruby-x86_64_linux", "bin", "ruby"), "")
    File.write(File.join(root, "pack", "ruby-4.0.0", "spec", "ruby", "default.mspec"), "")
    File.write(File.join(root, "pack", "ruby-4.0.0", "spec", "mspec", "README"), "")
    Outfit::Archive.pack(File.join(root, "pack", "ruby-x86_64_linux"), to: File.join(root, "tmp", "ruby", "ruby-4.0.0.x86_64_linux.tar.gz"))
    Outfit::Archive.pack(File.join(root, "pack", "ruby-4.0.0"), to: File.join(root, "ruby-4.0.0.tar.gz"))
    File.write(File.join(root, "inputs", "sources.yml"), "ruby:\n  version: 4.0.0\n  url: https://example.test/ruby-4.0.0.tar.gz\n  sha256: #{'a' * 64}\n")
  end
end
