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
    started:
    - "File.lchmod changes the mode"
    - "Process.kill signals the process group if the PID is zero"
  YAML

  def test_reads_the_counts_and_each_example_that_failed_once
    result = RubySpec::Result.parse("core", YAML_RESULTS)

    assert_equal ["core", 2159, 23_933, 2, 1], [result.directory, result.files, result.examples, result.failures, result.errors]
    assert_equal ["core: File.lchmod changes the mode", "core: Process.kill signals the process group if the PID is zero"], result.failed
  end

  # MSpec's exceptions that name no example, as a failure in a hook can,
  # are in no list of failing examples.
  def test_an_exception_with_no_failed_example_names_none
    result = RubySpec::Result.parse("core", "---\nexceptions:\n- \"An exception occurred during: before :all\\nboom\\n\"\nfiles: 1\nexamples: 1\nfailures: 0\nerrors: 1\nstarted:\n")

    assert_empty result.failed
    assert_equal 1, result.errors
  end

  def test_results_with_nothing_failed
    result = RubySpec::Result.parse("security", "---\nexceptions:\ntime: 1.5\nfiles: 13\nexamples: 34\nexpectations: 35\nfailures: 0\nerrors: 0\ntagged: 0\nstarted:\n")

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
    assert_raises(RubySpec::Error) { RubySpec::Result.parse("core", YAML_RESULTS[/.*(?=^started)/m]) }
  end

  # The entry of an example that +varies+ or fails in every run.
  def self.entry(reason, varies: false) = RubySpec::Exceptions::Entry.new(reason:, varies:)

  LISTED = { "core: File.lchmod changes the mode" => entry("musl has no lchmod"), "core: Dir.home works" => entry("no home") }.freeze

  # A Run of +results+, each a Result or the text of core's, +strict+ as
  # it is once UNLISTED_FAILS is true.
  def run_of(*results, name: "x86_64-linux", flags: [], listed: {}, implemented: [], unimplemented: [], strict: true)
    results = results.map { |result| result.is_a?(String) ? RubySpec::Result.parse("core", result) : result }
    RubySpec::Run.new(name:, flags:, results:, listed:, strict:, method_list: RubySpec::MethodList.new(implemented:, unimplemented:))
  end

  # Every failure needs a reason in the platform's list, and an example
  # the list holds that didn't fail makes the list out of date.
  def test_a_failure_not_listed_and_a_listed_example_that_didnt_fail_are_told_apart
    run = run_of(YAML_RESULTS, listed: LISTED)

    assert_equal ["failed on x86_64-linux, with no reason in tasks/ruby_spec/exceptions.yml: core: Process.kill signals the process group if the PID is zero"],
      run.faults.map { |found| found.lines.first.chomp }
    assert_equal ["listed in tasks/ruby_spec/exceptions.yml for x86_64-linux, and passed or implemented, or Ruby no longer has it: core: Dir.home works"], run.outdated
  end

  # A directory that left no results ran none of its examples to the end,
  # so its failed run is the one problem, not each example listed for it.
  def test_a_listed_example_of_a_directory_with_no_results_is_no_problem_of_its_own
    run = run_of(RubySpec::Result.unreadable("core", RubySpec::Error.new("MSpec wrote no results for core")), listed: LISTED)

    assert_equal ["failed on x86_64-linux, with no reason in tasks/ruby_spec/exceptions.yml: core: MSpec's run\n    MSpec wrote no results for core\n"], run.faults
    assert_empty run.outdated
  end

  def test_the_report_gives_each_directorys_counts_and_each_problem
    out = StringIO.new

    run = run_of(YAML_RESULTS, listed: LISTED)
    run.report(record: File.join(@folder, "lists", "x86_64-linux.txt"), out:)

    refute_predicate run, :passed?
    assert_equal <<~TEXT, out.string
      ruby/spec on the x86_64-linux ruby:
        core: 2159 files, 23933 examples, 2 failures, 1 errors
      ::warning::listed in tasks/ruby_spec/exceptions.yml for x86_64-linux, and passed or implemented, or Ruby no longer has it: core: Dir.home works
      ::error::failed on x86_64-linux, with no reason in tasks/ruby_spec/exceptions.yml: core: Process.kill signals the process group if the PID is zero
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
    nothing_failed = RubySpec::Result.parse("core", "---\nexceptions:\nfiles: 13\nexamples: 34\nfailures: 0\nerrors: 0\nstarted:\n")

    out = StringIO.new

    record = File.join(@folder, "lists", "ios.txt")
    found = "listed in tasks/ruby_spec/exceptions.yml for ios, and passed or implemented, or Ruby no longer has it: core: Dir.home works\n"

    run = run_of(nothing_failed, name: "ios", listed: { "core: Dir.home works" => entry("no home") })
    2.times { run.report(record:, out:) }

    assert_predicate run, :passed?

    assert_includes out.string, "::warning::#{found}"
    assert_equal found * 2, File.read(record), "the check of each device adds to the record"
  end

  # A directory MSpec wrote no results for fails with what went wrong.
  def test_the_report_says_why_a_directory_has_no_results
    result = RubySpec::Result.unreadable("optional", RubySpec::Error.new("MSpec wrote no results for optional"))
    out = StringIO.new

    run = run_of(result, name: "x64-mingw-ucrt")
    run.report(record: File.join(@folder, "none"), out:)

    refute_predicate run, :passed?
    assert_includes out.string, <<~TEXT
      ::error::failed on x64-mingw-ucrt, with no reason in tasks/ruby_spec/exceptions.yml: optional: MSpec's run
          MSpec wrote no results for optional
    TEXT
  end

  # What a phone's MSpec writes for an example that skips itself
  # (results.mspec), one that skips and fails too, and one that skips as a
  # list says it does.
  SKIPS = <<~YAML
    ---
    exceptions:
    - "The -n command line option runs the code ERROR\\nSkippedSpecError: iOS lets no app start a program: ruby -n\\n/spec/command_line/dash_n_spec.rb:9"
    - "Process.kill signals ERROR\\nSkippedSpecError: iOS lets no app start a program: ruby kill.rb\\n/spec/kill_spec.rb:9"
    - "An exception occurred during: after :each\\nProcess.kill signals ERROR\\nNoMethodError: undefined method 'cleanup' for nil\\n/spec/kill_spec.rb:9"
    - "IO#tty? returns true ERROR\\nSkippedSpecError: no terminal\\n/spec/tty_spec.rb:9"
    files: 13
    examples: 34
    failures: 0
    errors: 4
    started:
    - "The -n command line option runs the code"
  YAML

  def test_an_example_that_only_skipped_itself_is_no_failure_and_no_error
    result = RubySpec::Result.parse("core", SKIPS)

    assert_equal ["core: Process.kill signals"], result.failed
    assert_equal ["core: IO#tty? returns true", "core: The -n command line option runs the code"], result.skipped
    assert_equal 1, result.errors
  end

  # A skipped example checked nothing of the ruby, so the maintainer
  # decides whether the ruby may be released without it.
  def test_a_skipped_example_that_isnt_listed_fails_the_check_and_says_why_it_skipped
    record = File.join(@folder, "lists", "ios.txt")
    out = StringIO.new

    run = run_of(SKIPS, name: "ios", listed: { "core: Process.kill signals" => entry("a"), "core: IO#tty? returns true" => entry("b") })
    run.report(record:, out:)

    refute_predicate run, :passed?
    assert_includes out.string, "  core: 13 files, 34 examples, 0 failures, 1 errors, 2 skipped\n"
    skipped = "skipped on ios, with no reason in tasks/ruby_spec/exceptions.yml: core: The -n command line option runs the code (iOS lets no app start a program: ruby -n)\n"
    assert_includes out.string, "::error::#{skipped}"
    assert_equal skipped, File.read(record)
  end

  def test_a_method_that_the_ruby_doesnt_implement_and_isnt_listed_fails_the_check
    listed = { "Process.fork" => entry("a"), "IO#pressed?" => entry("b"), "File.lchmod" => entry("c", varies: true) }
    run = run_of(unimplemented: %w[Process.fork String#crypt], flags: %w[--yjit], listed:)

    refute_predicate run, :passed?
    assert_equal ["not implemented on x86_64-linux with --yjit, with no reason in tasks/ruby_spec/exceptions.yml: String#crypt"], run.faults
    assert_equal ["listed in tasks/ruby_spec/exceptions.yml for x86_64-linux, and passed or implemented, or Ruby no longer has it: IO#pressed?"], run.outdated
    assert_predicate run_of(unimplemented: %w[Process.fork], listed:), :passed?
  end

  # An example that fails on some computers only is right to be listed
  # where it passes too.
  def test_a_listed_example_that_varies_may_pass
    varying = { "core: Process.groups gets the groups" => entry("on some Macs", varies: true) }

    assert_empty run_of(YAML_RESULTS, listed: varying).outdated
  end

  def entry(...) = self.class.entry(...)

  # A record left by an earlier check would tell of a list since put right.
  def test_a_check_starts_with_no_record_of_an_earlier_one
    record = RubySpec.record("ios", @folder)
    FileUtils.mkdir_p(File.dirname(record))
    File.write(record, "old\n")

    RubySpec.command(%w[ios], root: @folder, main: -> (*, **) { [] }, holds_more: -> (_) { false })

    refute_path_exists record
  end

  def test_a_report_with_every_failure_explained_passes
    run = run_of(YAML_RESULTS, listed: { "core: File.lchmod changes the mode" => entry("a"), "core: Process.kill signals the process group if the PID is zero" => entry("b") })

    assert_predicate run, :passed?
  end

  # The results of +directory+ in which the examples +started+ start and
  # pass.
  def passing(directory, *started)
    RubySpec::Result.parse(directory, "---\nexceptions:\nfiles: 1\nexamples: 2\nfailures: 0\nerrors: 0\nstarted:\n#{started.map { |name| "- #{name}\n" }.join}")
  end

  # ruby/spec's guards leave out an example of what a ruby lacks, so both
  # rubies pass, and only the comparison shows it. An example started
  # twice under one name in one ruby, and once in the other, differs too.
  def test_an_example_that_starts_in_one_of_a_platforms_rubies_alone_is_a_difference
    default = run_of(passing("core", "Dir.home works", "Dir.home works", "File.lchmod changes"))
    opt_in = run_of(passing("core", "Dir.home works", "String#crypt hashes"))

    assert_equal [
      "on x86_64-linux, only the default ruby runs the example core: Dir.home works",
      "on x86_64-linux, only the default ruby runs the example core: File.lchmod changes",
      "on x86_64-linux, only the opt-in ruby runs the example core: String#crypt hashes",
    ], default.differences(opt_in)
    assert_empty default.differences(default)
  end

  # Until UNLISTED_FAILS is true, a ruby may be released with a skip or a
  # method that nobody listed, and each is a warning. A skip in one ruby
  # alone is no difference then, since nobody has said yet which vary.
  def test_what_isnt_listed_but_didnt_fail_is_a_warning_in_a_run_that_isnt_strict
    listed = { "core: Process.kill signals" => entry("a"), "core: IO#tty? returns true" => entry("b") }
    run = run_of(SKIPS, name: "ios", listed:, unimplemented: %w[Process.fork], strict: false)
    record = File.join(@folder, "lists", "ios.txt")
    out = StringIO.new
    run.report(record:, out:)

    assert_predicate run, :passed?
    refute_includes out.string, "::error::"
    assert_includes out.string, "::warning::skipped on ios, with no reason in tasks/ruby_spec/exceptions.yml: core: The -n command line option runs the code ("
    assert_includes out.string, "::warning::not implemented on ios, with no reason in tasks/ruby_spec/exceptions.yml: Process.fork\n"
    assert_equal ["skipped on ios"], File.readlines(record).map { |line| line[/\A[^,]+/] }
    assert_empty run.differences(run_of(passing("core", "The -n command line option runs the code"), name: "ios", listed:, strict: false))
    refute_predicate run_of(YAML_RESULTS, strict: false), :passed?, "a failure that isn't listed fails every run"
  end

  # An example that skips itself in one ruby alone ran in the other alone.
  # One that is listed as varying says nothing of either ruby.
  def test_an_example_that_skips_itself_in_one_ruby_alone_is_a_difference_unless_it_varies
    name = "core: The -n command line option runs the code"
    [[entry("a"), ["on ios, only the opt-in ruby runs the example #{name}"]], [entry("a", varies: true), []]].each do |reason, differences|
      skipping, running = [SKIPS, passing("core", name.delete_prefix("core: "))].map { |results| run_of(results, name: "ios", listed: { name => reason }) }

      assert_equal differences, skipping.differences(running)
    end
  end

  def test_a_method_that_one_of_a_platforms_rubies_alone_implements_is_a_difference
    default, opt_in = [%w[Dir.home File.lchmod], %w[Dir.home String#crypt]].map { |implemented| run_of(implemented:, flags: %w[--yjit]) }

    assert_equal [
      "on x86_64-linux with --yjit, only the default ruby implements the method File.lchmod",
      "on x86_64-linux with --yjit, only the opt-in ruby implements the method String#crypt",
    ], default.differences(opt_in)
  end

  # A directory whose run left no results has failed already, and would
  # otherwise make a difference of each of its examples.
  def test_a_directory_with_no_results_is_compared_with_nothing
    unreadable = RubySpec::Result.unreadable("core", RubySpec::Error.new("MSpec wrote no results for core"))
    broken = run_of(unreadable, passing("library", "Set works"))
    whole = run_of(passing("core", "Dir.home works"), passing("library", "Set works"))

    assert_empty whole.differences(broken)
    assert_empty broken.differences(whole)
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

  # The pins of a checkout that give a Rust for the platform named
  # +platform+.
  def pin_rust(root, platform)
    FileUtils.mkdir_p(File.join(root, "inputs"))
    File.write(File.join(root, "inputs", "sources.yml"), "ruby-build:\n  rust:\n    platforms:\n      #{platform}: {rustc: {}}\n")
  end

  # Ruby's maintainers support YJIT in no build of a Windows ruby's kind,
  # so the check runs all of ruby/spec again with every method compiled.
  def test_a_windows_ruby_that_holds_yjit_is_checked_again_with_every_method_compiled
    pin_rust(@folder, "x64-mingw-ucrt")
    launched = []
    desktop = lambda do |platform, flags:, **|
      launched << [platform, flags]
      run_of(flags.empty? ? YAML_RESULTS.sub(/^exceptions:.*(?=^time)/m, "exceptions:\n") : YAML_RESULTS, name: platform, flags:)
    end
    out = StringIO.new

    assert_equal [true, false], RubySpec.main("x64-mingw-ucrt", opt_in: false, root: @folder, desktop:, out:).map(&:passed?)

    assert_equal [["x64-mingw-ucrt", []], ["x64-mingw-ucrt", %w[--yjit --yjit-call-threshold=1]]], launched
    assert_includes out.string, "ruby/spec on the x64-mingw-ucrt ruby:\n"
    assert_includes out.string, "ruby/spec on the x64-mingw-ucrt ruby with --yjit --yjit-call-threshold=1:\n"
    assert_includes out.string, "::error::failed on x64-mingw-ucrt with --yjit --yjit-call-threshold=1, with no reason in tasks/ruby_spec/exceptions.yml: core: File.lchmod changes the mode\n"
    refute_includes out.string, "::error::failed on x64-mingw-ucrt, with"
  end

  def test_any_other_ruby_is_checked_once
    pin_rust(@folder, "x86_64-linux")

    assert_equal [[]], RubySpec.passes("x86_64-linux", @folder)
    assert_equal [[]], RubySpec.passes("aarch64-mingw-ucrt", @folder), "its pins give no Rust"
  end

  # A fixture starts the Ruby under test with the options the check gives
  # it.
  def test_each_ruby_of_a_run_starts_with_its_options
    assert_equal "--yjit --yjit-call-threshold=1", RubySpec.environment("/r/bin/ruby", "/tmp", RubyBuilder::Yjit::EVERY_METHOD).fetch("RUBY_FLAGS")
    stage_ruby(@folder)
    launches = []

    RubySpec.run("x86_64-linux", root: @folder, work: File.join(@folder, "work"), downloads: Tarballs.new(File.join(@folder, "ruby-4.0.0.tar.gz")), flags: %w[--yjit],
      launch: -> (env, _ruby, *arguments, **) { launches << [env.fetch("RUBY_FLAGS"), *arguments.first(2)] }, list: -> (_ruby, flags:) { launches << flags })

    assert_equal [["--yjit", "--yjit", "../mspec/bin/mspec-run"], ["--yjit"]], launches.uniq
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
        launches << { env:, ruby:, arguments:, chdir:, specs: Dir.children(chdir), mspec: Dir.children(File.join(chdir, "..", "mspec")) }
        output = arguments[arguments.index("-o") + 1]
        File.write(output, "---\nexceptions:\ntime: 1.5\nfiles: 3\nexamples: 34\nfailures: 0\nerrors: 0\nstarted:\n") unless arguments.last == "optional"
        true
      end

      run = RubySpec.run("x86_64-linux", root:, work: File.join(root, "work"), downloads: Tarballs.new(File.join(root, "ruby-4.0.0.tar.gz")), launch:, list: -> (ruby, **) { ruby })
      results = run.results

      assert_equal ["x86_64-linux", [], RubySpec::LISTED.fetch("x86_64-linux"), launches.first.fetch(:ruby)], [run.name, run.flags, run.listed, run.method_list]
      assert_equal RubySpec::DIRECTORIES, results.map(&:directory)
      assert_equal RubySpec::DIRECTORIES, launches.map { |each| each.fetch(:env).fetch("SPEC_TEMP_DIR").split(%r{[/\\]}).last }
      assert_equal [File.join(root, "work", "ruby", "ruby-x86_64_linux", "bin", "ruby")], launches.map { |each| each.fetch(:ruby) }.uniq
      assert_equal [["-B", RubySpec::RESULTS, "core"]], launches.map { |each| each.fetch(:arguments).last(3) }.select { |last| last.last == "core" }
      assert_equal [["GEM_HOME", nil]], launches.map { |each| each.fetch(:env).assoc("GEM_HOME") }.uniq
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
    RubySpec::LISTED.each do |platform, failing|
      assert_includes [*Outfit::Platform.names, *RubySpec::Phone::PLATFORMS], platform
      failing.each do |name, entry|
        assert_includes [*RubySpec::DIRECTORIES, nil], name[/\A\w+(?=: )/], name
        refute_empty entry.reason.strip, name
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
