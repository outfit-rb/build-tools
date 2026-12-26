# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require "yaml"
require_relative "download_cache"
require_relative "release_name"
require_relative "../lib/outfit/archive"
require_relative "../lib/outfit/platform"
require_relative "ruby_spec/exceptions"
require_relative "ruby_spec/method_list"
require_relative "ruby_spec/result"
require_relative "ruby_spec/run"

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
# reason, in the one file that only humans edit (Exceptions), or the
# check fails. An example that skips itself and a method that the ruby
# defines and doesn't implement have to be listed too: each that isn't
# is a warning, or a failure once UNLISTED_FAILS is true. Something
# listed that the ruby does after all is only ever a warning: Ruby's
# tarball brings its specs, so a new Ruby can fix, rename, or remove an
# example, which is no fault of the ruby's and mustn't hold its release
# until a person edits the file. The check records what is out of date
# (RubySpec.record), and ruby-issues.yml keeps an issue of it.
#
# A platform's default and opt-in rubies run every program and gem the
# same (licensing.md's "Two rubies"), so the check of both fails too
# when an example starts in one of them alone, or one of them alone
# implements a method (Run#differences). Nothing may list such a
# difference.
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

  # THE SWITCH: whether a ruby fails for each skip and each unimplemented
  # method that Exceptions doesn't list, as it fails for each failure.
  # Each is a warning while it is false. Make it true once the maintainer
  # has listed those that the rubies have (outfit-rb/build-tools#156);
  # nothing else has to change.
  UNLISTED_FAILS = false

  # ruby/spec's directories of specs: all of them.
  DIRECTORIES = %w[command_line language core library security optional].freeze

  # MSpec's configuration that names in its results each example that
  # started, and each that skipped itself.
  RESULTS = File.join(__dir__, "ruby_spec", "results.mspec")

  # What each platform's rubies may fail, skip, or lack, each with its
  # reason (Exceptions::Entry), by platform.
  LISTED = Exceptions::NAMES.keys.to_h { |platform| [platform, Exceptions.on(platform)] }.freeze

  # The file that holds what a check of +platform+'s rubies found out of
  # date in Exceptions, a line for each, under +root+'s tmp; none when it
  # found nothing. rubies.yml uploads it, and ruby-issues.yml
  # keeps the lines in an issue (RubyIssues::LISTS).
  def self.record(platform, root)
    File.join(root, "tmp", "ruby-spec", "lists", "#{platform}.txt")
  end

  # Runs every directory of ruby/spec with +platform+'s ruby, or with
  # +opt_in+ its opt-in ruby, which the build of the checkout at +root+
  # left in tmp/ruby, in the folder +work+, with Ruby's tarball from
  # +downloads+, and returns what it found, a Run. +launch+ starts each
  # directory's MSpec as Kernel.system does, +flags+ are options that
  # every Ruby of the run starts with, and +list+ lists the ruby's
  # methods (MethodList.of).
  def self.run(platform, root:, work:, downloads: DownloadCache.new, opt_in: false, flags: [], launch: Kernel.method(:system), list: MethodList.method(:of))
    sources = YAML.safe_load_file(File.join(root, "inputs", "sources.yml"))
    FileUtils.rm_rf(work)
    ruby = program(platform, sources, root:, work:, opt_in:)
    specs = unpack_specs(sources.fetch("ruby"), work:, downloads:)
    base = temporary_base(tmp: "/tmp", writable: File.writable?("/tmp"), windows: Gem.win_platform?, system: Dir.tmpdir)
    results = Dir.mktmpdir("rs", base) do |temporary|
      DIRECTORIES.map { |directory| run_directory(ruby, directory, specs:, work:, temporary:, flags:, launch:) }
    end
    Run.new(name: platform, flags:, results:, method_list: list.call(ruby, flags:), listed: LISTED.fetch(platform, {}), strict: UNLISTED_FAILS)
  end

  # Checks +platform+'s ruby, or with +opt_in+ its opt-in ruby, which the
  # build of the checkout at +root+ left in tmp/ruby, in a folder of
  # tmp/ruby-spec, and returns each Run, reported on +out+: a phone's in an
  # app on each of its devices (+phone+, Phone), and any other's with
  # +desktop+ (RubySpec.run), once for each of its .passes.
  def self.main(platform, opt_in:, root:, phone: Phone, desktop: method(:run), out: $stdout)
    work = File.join(root, "tmp", "ruby-spec", opt_in ? "#{platform}-optin" : platform)
    runs = if phone::PLATFORMS.include?(platform)
      phone.devices(platform, root:, work: File.join(work, "device")).lazy.map { |device| phone.check(platform, device:, root:, work: File.join(work, "check"), opt_in:, out:) }
    else
      passes(platform, root).lazy.map { |flags| desktop.call(platform, root:, work:, opt_in:, flags:) }
    end
    runs.map { |run| run.tap { run.report(record: record(platform, root), out:) } }.to_a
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
  # with no record left of an earlier check (RubySpec.record), says on
  # +out+ each difference between the two (Run#differences), and returns
  # the exit status: 0 when every run passed and there is no difference,
  # 1 otherwise, and nil for arguments it can't read.
  def self.command(arguments, root:, main: method(:main), holds_more: method(:holds_more?), out: $stdout)
    platform, kind = arguments
    return nil unless platform && arguments.size <= 2 && KINDS.include?(kind)

    FileUtils.rm_f(record(platform, root))
    kinds = { "optin" => [true], "released" => [false, *(true if holds_more.call(platform))] }.fetch(kind, [false])
    runs = kinds.map { |opt_in| main.call(platform, opt_in:, root:) }
    differences = runs.transpose.flat_map { |default, opt_in| opt_in ? default.differences(opt_in) : [] }
    differences.each { |line| out.puts "::error::#{line}" }
    out.puts DIFFERENT unless differences.empty?
    out.puts UNLISTED unless runs.flatten.all? { |run| run.unlisted.values.all?(&:empty?) }
    (runs.flatten.all?(&:passed?) && differences.empty?) ? 0 : 1
  end

  # What the check says after what it found that isn't listed.
  UNLISTED = <<~TEXT
    Only humans may edit #{Exceptions::PATH}. An agent that meets something it doesn't list reports it to the
    maintainer, and never adds it.
  TEXT

  # What the check says after the differences it found.
  DIFFERENT = <<~TEXT
    Both of a platform's rubies run every program and gem the same (licensing.md, "Two rubies"), so no file lists a
    difference between them. An agent that meets one reports it to the maintainer.
  TEXT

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
    launch.call(env, ruby, *flags, *arguments(directory, output).insert(-2, "-B", RESULTS), chdir: specs)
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
