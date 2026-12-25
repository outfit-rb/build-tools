# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require "yaml"
require_relative "download_cache"
require_relative "release_name"
require_relative "../lib/outfit/archive"
require_relative "../lib/outfit/platform"
require_relative "ruby_spec/exceptions"

# Checks a ruby with all of ruby/spec, every directory, optional
# included: ruby/spec is the specification of how a Ruby behaves, and a
# ruby carries Outfit's patches to Ruby's source, and is relocated and
# pruned, so only a run of the whole of it shows that the ruby behaves as
# Ruby does.
#
# The specs are the ones Ruby's tarball holds (spec/ruby and spec/mspec),
# which Ruby's maintainers keep in step with that Ruby, so a move of
# Ruby's pin moves the specs with it, and nothing pins them apart. MSpec
# runs each directory with the ruby under test, from the archive the
# build left in tmp/ruby, unpacked elsewhere, as a person who takes the
# ruby runs it; optional's C API specs compile against the ruby's own
# headers with the computer's compiler.
#
# Every example that fails has to be listed for the platform, with its
# reason (Exceptions), or the check fails. A listed example that didn't fail
# is only a warning: Ruby's tarball brings its specs, so a new Ruby can
# fix, rename, or remove an example, which is no fault of the ruby's and
# mustn't hold its release until a person edits a list. The check records
# it (RubySpec.record), and ruby-issues.yml keeps an issue of it.
#
#   ruby tasks/ruby_spec.rb PLATFORM [optin]   # after ruby tasks/ruby_builder.rb PLATFORM [optin]
#   ruby tasks/ruby_spec.rb PLATFORM released  # after building both
#
# checks PLATFORM's default ruby, or with optin its opt-in ruby, against
# the same list, and a Windows ruby that holds YJIT a second time, with
# YJIT compiling every method (RubySpec.passes); with released, the
# default ruby, and the opt-in ruby too where it holds more
# (RubySpec.command).
module RubySpec
  # MSpec wrote no results Outfit can read.
  class Error < StandardError; end

  # ruby/spec's directories of specs: all of them.
  DIRECTORIES = %w[command_line language core library security optional].freeze

  # MSpec's configuration that names in its results each example that
  # skips itself (skips.mspec).
  SKIPS_REPORTED = File.join(__dir__, "ruby_spec", "skips.mspec")

  # The examples each platform's rubies may fail or skip, each with its
  # reason (Exceptions::Entry), by platform.
  LISTED = Exceptions::NAMES.keys.to_h { |platform| [platform, Exceptions.examples(platform)] }.freeze

  # What MSpec found in one directory: its counts, the examples that
  # failed or raised, and those that skipped themselves (which only a
  # phone's MSpec reports, skips.mspec), each named for the directory and
  # its description, and what MSpec said of each, by name.
  Result = Data.define(:directory, :files, :examples, :failures, :errors, :failed, :skipped, :messages) do
    # The result in +text+, as MSpec's YAML formatter writes it, of the
    # run of +directory+. The formatter writes each exception with
    # String#inspect, which escapes a # before {, $, or @ as \#, an escape
    # YAML doesn't have, so the # goes back first. Raises RubySpec::Error
    # when the text is no YAML, or holds no counts, as when MSpec stopped
    # before it wrote them.
    def self.parse(directory, text)
      data = begin
        YAML.safe_load(text.to_s.gsub(/\\#(?=[{$@])/, "#"))
      rescue Psych::SyntaxError => e
        raise Error, "MSpec's results for #{directory} are no YAML: #{e.message}"
      end
      raise Error, "MSpec wrote no results for #{directory}" unless data.is_a?(Hash) && data.key?("examples")

      found = Array(data["exceptions"]).each_with_object({}) do |exception, found|
        line = exception.lines.map(&:chomp).find { |each| each.end_with?(" FAILED", " ERROR") }
        (found["#{directory}: #{line.sub(/ (?:FAILED|ERROR)\z/, '')}"] ||= []) << exception.chomp if line
      end
      skipped, failed = found.partition { |_, exceptions| exceptions.all?(SKIP) }.map { |some| some.map(&:first).sort }
      new(directory:, files: data.fetch("files"), examples: data.fetch("examples"), failures: data.fetch("failures"),
        errors: data.fetch("errors") - found.values.flatten.grep(SKIP).size, failed:, skipped:,
        messages: found.transform_values { |each| each.join("\n\n") })
    end

    # The result of a run of +directory+ that left nothing to read, for
    # the +error+ that says why.
    def self.unreadable(directory, error)
      name = "#{directory}: MSpec's run"
      new(directory:, files: 0, examples: 0, failures: 0, errors: 1, failed: [name], skipped: [], messages: { name => error.message })
    end

    # Whether MSpec ran the directory and left results to read.
    def read?
      files.positive?
    end
  end

  # What MSpec's results hold of an example that skipped itself: after its
  # description, the exception MSpec skips with, and why.
  SKIP = /^.* ERROR\nSkippedSpecError: (?<why>.*)$/

  # The failures no reason explains; and what is out of date in the list:
  # the examples that skipped themselves and aren't listed, and the listed
  # ones that neither failed nor skipped, though they do in every run.
  Judgment = Data.define(:unexplained, :unlisted, :passing)

  # Judges +results+ against +listed+, a platform's list by example. An
  # example of a directory whose run left no results is judged by the
  # failure of that run alone.
  def self.judge(results, listed)
    failed = results.flat_map(&:failed)
    skipped = results.flat_map(&:skipped)
    ran = results.select(&:read?).map(&:directory)
    expected = listed.select { |example, entry| !entry.varies && ran.include?(example[/\A\w+/]) }.keys
    Judgment.new(unexplained: failed - listed.keys, unlisted: skipped - listed.keys, passing: expected - failed - skipped)
  end

  # What +judged+, of the runs on +platform+'s ruby, says is out of date in
  # the platform's list, a line for each example, with why each skipped one
  # skipped itself, from +messages+.
  def self.outdated(platform, judged, messages)
    skips = judged.unlisted.map { |example| "skipped on #{platform}, with no reason in #{Exceptions::PATH}: #{example} (#{messages.fetch(example)[SKIP, :why]})" }
    skips + judged.passing.map { |example| "listed in #{Exceptions::PATH} for #{platform}, and passed, or ruby/spec no longer has it: #{example}" }
  end

  # Says on +out+ what +results+, the runs on +platform+'s ruby, found,
  # with GitHub's workflow commands for each failure +listed+ doesn't
  # explain, followed by what MSpec said of it, and each line of what is
  # out of date in the list, which it adds to the file +record+ too, and
  # returns the exit status: 1 when a failure is unexplained, and 0
  # otherwise. +flags+ are the options Ruby ran with, which it names.
  def self.report(platform, results, listed, record:, flags: [], out: $stdout)
    with = " with #{flags.join(' ')}" unless flags.empty?
    out.puts "ruby/spec on the #{platform} ruby#{with}:"
    results.each do |result|
      out.puts "  #{result.directory}: #{result.files} files, #{result.examples} examples, #{result.failures} failures, #{result.errors} errors" \
        "#{", #{result.skipped.size} skipped" unless result.skipped.empty?}"
    end
    judged = judge(results, listed)
    messages = results.map(&:messages).reduce({}, :merge)
    outdated = outdated(platform, judged, messages)
    outdated.each { |line| out.puts "::warning::#{line}" }
    unless outdated.empty?
      FileUtils.mkdir_p(File.dirname(record))
      File.write(record, outdated.map { |line| "#{line}\n" }.join, mode: "a")
    end
    judged.unexplained.each do |example|
      out.puts "::error::failed on #{platform}#{with}, with no reason in #{Exceptions::PATH}: #{example}"
      out.puts indented(messages.fetch(example))
    end
    judged.unexplained.empty? ? 0 : 1
  end

  # The file that holds what a check of +platform+'s rubies found out of
  # date in its list, a line for each example, under +root+'s tmp; none
  # when it found nothing. rubies.yml uploads it, and ruby-issues.yml
  # keeps the lines in an issue (RubyIssues::LISTS).
  def self.record(platform, root)
    File.join(root, "tmp", "ruby-spec", "lists", "#{platform}.txt")
  end

  # +message+ indented four spaces, as a report gives what MSpec said, with
  # each blank line empty.
  def self.indented(message)
    message.lines.map { |line| line.strip.empty? ? "\n" : "    #{line.chomp}\n" }.join
  end

  # Runs every directory of ruby/spec with +platform+'s ruby, or with
  # +opt_in+ its opt-in ruby, which the build of the checkout at +root+
  # left in tmp/ruby, in the folder +work+, with Ruby's tarball from
  # +downloads+, and returns each directory's Result. +launch+ starts
  # each directory's MSpec as Kernel.system does, and +flags+ are options
  # that every Ruby of the run starts with.
  def self.run(platform, root:, work:, downloads: DownloadCache.new, opt_in: false, flags: [], launch: Kernel.method(:system))
    sources = YAML.safe_load_file(File.join(root, "inputs", "sources.yml"))
    FileUtils.rm_rf(work)
    ruby = program(platform, sources, root:, work:, opt_in:)
    specs = unpack_specs(sources.fetch("ruby"), work:, downloads:)
    base = temporary_base(tmp: "/tmp", writable: File.writable?("/tmp"), windows: Gem.win_platform?, system: Dir.tmpdir)
    Dir.mktmpdir("rs", base) do |temporary|
      DIRECTORIES.map { |directory| run_directory(ruby, directory, specs:, work:, temporary:, flags:, launch:) }
    end
  end

  # Checks +platform+'s ruby, or with +opt_in+ its opt-in ruby, which the
  # build of the checkout at +root+ left in tmp/ruby, in a folder of
  # tmp/ruby-spec, and returns the exit status (RubySpec.report): a
  # phone's in an app on each of its devices (+phone+, Phone), the worse
  # status being the check's, and any other's with +desktop+
  # (RubySpec.run), once for each of its .passes.
  def self.main(platform, opt_in:, root:, phone: Phone, desktop: method(:run), out: $stdout)
    work = File.join(root, "tmp", "ruby-spec", opt_in ? "#{platform}-optin" : platform)
    record = record(platform, root)
    if phone::PLATFORMS.include?(platform)
      devices = phone.devices(platform, root:, work: File.join(work, "device"))
      return devices.map { |device| phone.check(platform, device:, root:, work: File.join(work, "check"), record:, opt_in:, out:) }.max
    end

    passes(platform, root).map do |flags|
      report(platform, desktop.call(platform, root:, work:, opt_in:, flags:), LISTED.fetch(platform, {}), record:, flags:, out:)
    end.max
  end

  # The options Ruby starts with in each run of ruby/spec that checks the
  # desktop +platform+'s ruby, built from the pins of the checkout at
  # +root+: none, and for a Windows ruby that holds YJIT, a second run with
  # every method compiled. Ruby's maintainers test YJIT on the other
  # platforms, and on Windows only in builds made with Microsoft's compiler.
  def self.passes(platform, root)
    return [[]] unless Outfit::Platform.find(platform).windows?

    yjit = RubyBuilder::Yjit.rust(YAML.safe_load_file(File.join(root, "inputs", "sources.yml")), platform)
    [[], *([RubyBuilder::Yjit::EVERY_METHOD] if yjit)]
  end

  # What the command line +arguments+ name: a platform's default ruby
  # with PLATFORM, its opt-in ruby with PLATFORM optin, and with PLATFORM
  # released each ruby a release publishes for it that is built from
  # files of its own: the default ruby, and the opt-in ruby where it
  # holds more than the default ruby (+holds_more+, RubySpec.holds_more?).
  # Any other opt-in ruby is the default ruby's files
  # (RubyBuilder::DefaultCopy), which the default ruby's check covers.
  # Checks each with +main+ (RubySpec.main) from the checkout at +root+,
  # with no record left of an earlier check (RubySpec.record),
  # and returns the worse exit status, or nil for arguments it can't
  # read.
  def self.command(arguments, root:, main: method(:main), holds_more: method(:holds_more?))
    platform, kind = arguments
    return nil unless platform && arguments.size <= 2 && KINDS.include?(kind)

    FileUtils.rm_f(record(platform, root))
    kinds = { "optin" => [true], "released" => [false, *(true if holds_more.call(platform))] }.fetch(kind, [false])
    kinds.map { |opt_in| main.call(platform, opt_in:, root:) }.max
  end

  # The words the command takes after a platform, nil being none.
  KINDS = [nil, "optin", "released"].freeze

  # Whether +platform+'s opt-in ruby holds more than its default ruby, as
  # the platform's recipe says (RubyBuilder::Recipe#opt_in_holds_more?).
  def self.holds_more?(platform)
    RubyBuilder.new(platform: RubyBuilder.platform(platform)).recipe.opt_in_holds_more?
  end

  # Where MSpec's temporary folder goes: under +tmp+ when the computer
  # has it and may write there (+writable+), or else, and on +windows+,
  # under +system+, its temporary folder. MSpec makes UNIX sockets there,
  # whose path holds at most 104 bytes on macOS and 108 on Linux, and
  # +system+ is long on macOS. On Windows, Ruby calls /tmp writable, and
  # its real path, C:/tmp, is one MSpec refuses as not under /tmp.
  def self.temporary_base(tmp:, writable:, windows:, system:)
    (writable && !windows) ? tmp : system
  end

  # The environment mspec-run runs in: the Ruby under test, +ruby+, as
  # RUBY_EXE, with +flags+ as RUBY_FLAGS, which fixtures start it with, and
  # which MSpec sets only from a target and flags (MSpecScript#setup_env)
  # that ruby/spec's default.mspec doesn't give; and +temporary+ as the
  # folder for temporary files.
  def self.environment(ruby, temporary, flags = [])
    { "RUBY_EXE" => ruby, "RUBY_FLAGS" => flags.join(" "), "SPEC_TEMP_DIR" => temporary }
  end

  # What the Ruby under test is given to run +directory+ of ruby/spec,
  # from ruby/spec's folder, with MSpec's results written as YAML to
  # +output+.
  def self.arguments(directory, output)
    [File.join("..", "mspec", "bin", "mspec-run"), "-B", "default.mspec", "-f", "yaml", "-o", output, directory]
  end

  # The Result of MSpec's run of +directory+ of +specs+ with +ruby+,
  # started with +flags+, whose temporary files go in a folder of
  # +temporary+.
  private_class_method def self.run_directory(ruby, directory, specs:, work:, temporary:, flags:, launch:)
    output = File.join(work, "#{directory}.yml")
    # A GEM_HOME of whoever runs the check, such as the Alpine image's,
    # makes ruby/spec skip examples of the ruby's own gems.
    env = environment(ruby, File.join(temporary, directory), flags).merge("GEM_HOME" => nil)
    launch.call(env, ruby, *flags, *arguments(directory, output).insert(-2, "-B", SKIPS_REPORTED), chdir: specs)
    Result.parse(directory, File.exist?(output) ? File.read(output) : "")
  rescue Error => e
    Result.unreadable(directory, e)
  end

  # The program of +platform+'s ruby, or with +opt_in+ its opt-in ruby's,
  # unpacked from its archive (RubySpec.unpack). A Windows ruby's program
  # is ruby.exe, whichever computer unpacks it.
  def self.program(platform, sources, root:, work:, opt_in: false)
    program = Outfit::Platform.find(platform).windows? ? "ruby.exe" : "ruby"
    File.join(unpack(platform, sources, root:, work:, opt_in:), "bin", program)
  end

  # The folder of +platform+'s ruby, or with +opt_in+ its opt-in ruby's,
  # unpacked from its archive in +root+'s tmp/ruby, where the build left
  # it, into +work+. +sources+ holds the pins, which name the version of
  # Ruby its archive is named for.
  def self.unpack(platform, sources, root:, work:, opt_in: false)
    archive = File.join(root, "tmp", "ruby", ReleaseName.assets(ReleaseName.ruby_version(sources), platform, opt_in:).fetch(:archive))
    Outfit::Archive.unpack(archive, into: File.join(work, "ruby"))
    File.join(work, "ruby", ReleaseName.folder(platform, opt_in:))
  end

  # The folder of ruby/spec that Ruby's tarball, as +pin+ pins it, holds,
  # unpacked into +work+ with MSpec beside it.
  def self.unpack_specs(pin, work:, downloads:)
    tarball = downloads.fetch(pin.fetch("url"), pin.fetch("sha256"))
    top = Outfit::Archive.names(tarball).first.to_s.strip.split("/").first
    source = File.join(work, "source")
    Outfit::Archive.unpack(tarball, into: source, only: ["#{top}/spec/ruby", "#{top}/spec/mspec"])
    File.join(source, top, "spec", "ruby")
  end
end

require_relative "ruby_spec/phone"

if $PROGRAM_NAME == __FILE__
  exit RubySpec.command(ARGV, root: File.expand_path("..", __dir__)) || abort("usage: ruby tasks/ruby_spec.rb PLATFORM [optin|released]")
end
