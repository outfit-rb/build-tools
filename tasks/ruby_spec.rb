# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require "yaml"
require_relative "download_cache"
require_relative "release_name"
require_relative "../lib/outfit/archive"
require_relative "../lib/outfit/platform"
require_relative "ruby_spec/phone_failures"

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
# Every example that fails needs a reason in FAILING, by platform, or the
# check fails. A listed example that passes is only a warning: whether
# an example fails can depend on the computer that runs it as well as on
# the ruby.
#
#   ruby tasks/ruby_spec.rb PLATFORM [optin]   # after ruby tasks/ruby_builder.rb PLATFORM [optin]
#
# checks PLATFORM's default ruby, or with optin its opt-in ruby, against
# the same list.
module RubySpec
  # MSpec wrote no results Outfit can read.
  class Error < StandardError; end

  # MSpec's results are empty, or hold no counts.
  class NoResults < Error; end

  # ruby/spec's directories of specs: all of them.
  DIRECTORIES = %w[command_line language core library security optional].freeze

  # The examples that fail on a platform's ruby, each as its directory and
  # MSpec's description of it, with the reason it fails there.
  FAILING = {
    "library: Syslog.log accepts undefined priorities" =>
      "musl's syslog() logs nothing, not even to stderr under LOG_PERROR, for a priority with a bit outside the " \
      "facility and level (priority & ~0x3ff, in __vsyslog of src/misc/syslog.c, musl 1.2.6), and the example's " \
      "priority, 1337, has one",
  }.freeze.then do |musl|
    { "x86_64-linux-musl" => musl, "aarch64-linux-musl" => musl, "ios" => PhoneFailures::IOS, "android" => PhoneFailures::ANDROID }
  end.freeze

  # What MSpec found in one directory: its counts, the examples that
  # failed or raised, each named for the directory and its description,
  # and what MSpec said of each, by name; and, for a directory that wrote
  # no results and is in quarantine (PhoneFailures::QUARANTINED), the
  # Quarantine.
  Result = Data.define(:directory, :files, :examples, :failures, :errors, :failed, :messages, :quarantine) do
    def initialize(quarantine: nil, **fields)
      super
    end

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
      raise NoResults, "MSpec wrote no results for #{directory}" unless data.is_a?(Hash) && data.key?("examples")

      messages = Array(data["exceptions"]).each_with_object({}) do |exception, found|
        line = exception.lines.map(&:chomp).find { |each| each.end_with?(" FAILED", " ERROR") }
        (found["#{directory}: #{line.sub(/ (?:FAILED|ERROR)\z/, '')}"] ||= []) << exception.chomp if line
      end
      new(directory:, files: data.fetch("files"), examples: data.fetch("examples"), failures: data.fetch("failures"),
        errors: data.fetch("errors"), failed: messages.keys.sort, messages: messages.transform_values { |each| each.join("\n\n") })
    end

    # The result of a run of +directory+ that left nothing to read, for
    # the +error+ that says why.
    def self.unreadable(directory, error)
      name = "#{directory}: MSpec's run"
      new(directory:, files: 0, examples: 0, failures: 0, errors: 1, failed: [name], messages: { name => error.message })
    end

    # The result of a run of +directory+ that left nothing to read, for the
    # +error+ that says why, which +quarantine+ keeps from failing the check.
    def self.quarantined(directory, error, quarantine)
      new(directory:, files: 0, examples: 0, failures: 0, errors: 0, failed: [], messages: { "#{directory}: MSpec's run" => error.message }, quarantine:)
    end
  end

  # The failures no reason explains, and the listed failures that passed.
  Judgment = Data.define(:unexplained, :passing)

  # +failed+, the examples that failed, against +listed+, the failures a
  # platform's list explains, by example.
  def self.judge(failed, listed)
    Judgment.new(unexplained: failed - listed.keys, passing: listed.keys - failed)
  end

  # Says on +out+ what +results+, the runs on +platform+'s ruby, found,
  # with GitHub's workflow commands for each failure +listed+ doesn't
  # explain, followed by what MSpec said of it, each listed one that
  # passed, and each directory in quarantine that ended without results, with
  # the issue and what its launch left, and returns the exit status: 1
  # when a failure is unexplained, and 0 otherwise.
  def self.report(platform, results, listed, out: $stdout)
    out.puts "ruby/spec on the #{platform} ruby:"
    results.each do |result|
      out.puts "  #{result.directory}: #{result.files} files, #{result.examples} examples, #{result.failures} failures, #{result.errors} errors"
    end
    judged = judge(results.flat_map(&:failed), listed)
    judged.passing.each { |example| out.puts "::warning::listed as failing on #{platform}, and passed: #{example}" }
    results.select(&:quarantine).each do |result|
      out.puts "::warning::#{result.directory} ended without results on #{platform}, and wasn't judged (#{result.quarantine.issue}): #{result.quarantine.reason}"
      out.puts indented(result.messages.values.first)
    end
    messages = results.map(&:messages).reduce({}, :merge)
    judged.unexplained.each do |example|
      out.puts "::error::failed on #{platform}, with no reason in RubySpec::FAILING: #{example}"
      out.puts indented(messages.fetch(example))
    end
    judged.unexplained.empty? ? 0 : 1
  end

  # +message+ indented four spaces, as a report gives what MSpec said, with
  # each blank line empty.
  def self.indented(message)
    message.lines.map { |line| line.strip.empty? ? "\n" : "    #{line.chomp}\n" }.join
  end

  # Runs every directory of ruby/spec with +platform+'s ruby, or with
  # +opt_in+ its opt-in ruby, which the build of the checkout at +root+
  # left in tmp/ruby, in the folder +work+, with Ruby's tarball from
  # +downloads+, and returns each directory's Result.
  def self.run(platform, root:, work:, downloads: DownloadCache.new, opt_in: false)
    sources = YAML.safe_load_file(File.join(root, "inputs", "sources.yml"))
    FileUtils.rm_rf(work)
    ruby = program(platform, sources, root:, work:, opt_in:)
    specs = unpack_specs(sources.fetch("ruby"), work:, downloads:)
    base = temporary_base(tmp: "/tmp", writable: File.writable?("/tmp"), windows: Gem.win_platform?, system: Dir.tmpdir)
    Dir.mktmpdir("rs", base) do |temporary|
      DIRECTORIES.map { |directory| run_directory(ruby, directory, specs:, work:, temporary:) }
    end
  end

  # Checks +platform+'s ruby, or with +opt_in+ its opt-in ruby, which the
  # build of the checkout at +root+ left in tmp/ruby, in a folder of
  # tmp/ruby-spec, and returns the exit status (RubySpec.report): a
  # phone's in an app on a device (+phone+, Phone), and any other's with
  # +desktop+ (RubySpec.run).
  def self.main(platform, opt_in:, root:, phone: Phone, desktop: method(:run), out: $stdout)
    work = File.join(root, "tmp", "ruby-spec", opt_in ? "#{platform}-optin" : platform)
    if phone::PLATFORMS.include?(platform)
      return phone.check(platform, device: phone.device(platform, root:, work: File.join(work, "device")), root:, work: File.join(work, "check"), out:)
    end

    report(platform, desktop.call(platform, root:, work:, opt_in:), FAILING.fetch(platform, {}), out:)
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
  # RUBY_EXE, with no RUBY_FLAGS, which fixtures start it with, and which
  # MSpec sets only from a target and flags (MSpecScript#setup_env) that
  # ruby/spec's default.mspec doesn't give; and +temporary+ as the folder
  # for temporary files.
  def self.environment(ruby, temporary)
    { "RUBY_EXE" => ruby, "RUBY_FLAGS" => "", "SPEC_TEMP_DIR" => temporary }
  end

  # What the Ruby under test is given to run +directory+ of ruby/spec,
  # from ruby/spec's folder, with MSpec's results written as YAML to
  # +output+.
  def self.arguments(directory, output)
    [File.join("..", "mspec", "bin", "mspec-run"), "-B", "default.mspec", "-f", "yaml", "-o", output, directory]
  end

  # The Result of MSpec's run of +directory+ of +specs+ with +ruby+,
  # whose temporary files go in a folder of +temporary+.
  private_class_method def self.run_directory(ruby, directory, specs:, work:, temporary:)
    output = File.join(work, "#{directory}.yml")
    system(environment(ruby, File.join(temporary, directory)), ruby, *arguments(directory, output), chdir: specs)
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
  platform, kind = ARGV
  abort "usage: ruby tasks/ruby_spec.rb PLATFORM [optin]" unless platform && [nil, "optin"].include?(kind)
  exit RubySpec.main(platform, opt_in: kind == "optin", root: File.expand_path("..", __dir__))
end
