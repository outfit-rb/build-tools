# frozen_string_literal: true

require "bundler"
require "digest"
require "fileutils"
require "json"
require "open3"
require "yaml"
require_relative "download_cache"
require_relative "license_audit"
require_relative "release_archive"
require_relative "release_name"
require_relative "ruby_source"
require_relative "../lib/outfit/download"
require_relative "../lib/outfit/platform"

# Builds a ruby.
#
# On macOS and Linux, a ruby is the Ruby its build compiles from source:
# Ruby's program (bin/ruby) and its shared libruby, Ruby's standard
# library, default gems, and bundled gems, its CA bundle, and the license
# notices of everything it carries. Each builds on its own platform's
# computer. On Windows, a ruby is Ruby built from source in MSYS2, on
# Windows, with the notices. On the phones, a ruby is Ruby alone, as
# OutfittedRuby.xcframework for iOS and for visionOS, and
# OutfittedRuby.aar for Android.
#
# Before it archives a ruby, the builder audits it (LicenseAudit,
# against inputs/licenses.yml) and refuses to archive one that breaks
# Outfit's license policy. The audit's findings become the
# ruby's notices/NOTICES.txt and notices/sbom.spdx.json, and, beside
# the archive, the release assets that go with it: the SBOM, the
# NOTICES, and the source of what the ruby holds under a license that
# asks for it.
#
# Every input comes from inputs/sources.yml and is checked against its
# SHA-256. The steps that differ by operating system (building Ruby,
# compiling, stripping, libxcrypt) live in a recipe per OS: Darwin and
# Linux, which share Unix, and Windows.
#
# What a ruby leaves out follows one rule: a program's Ruby
# code must run as it does under a standard Ruby 4.1, so a ruby
# keeps everything such a Ruby installs that running Ruby code can
# reach (every default and bundled gem, its executables, the gem cache,
# the C extensions, RbConfig.ruby) and prunes only what no running Ruby
# code reads: documentation, man pages, the headers of gems' extensions,
# static and import libraries, and debug information. Ruby's own headers
# stay, since require "mkmf" reads them. Size matters less than that
# rule.
#
# Every platform also has an opt-in ruby (docs/contributors/licensing.md,
# "Two rubies"), which a release publishes under names of its own, and
# which a builder made with +opt_in+ builds and audits whole, in a work
# folder of its own. Where it holds what the default ruby holds, it is
# made of the default ruby's files (DefaultCopy).
#
# Run it as rake ruby (or rake "ruby[x64-mingw-ucrt]", and
# rake "ruby[x64-mingw-ucrt,optin]" for its opt-in ruby), or
# as ruby tasks/ruby_builder.rb [PLATFORM [optin]] in a container
# that has a C toolchain and any Ruby. ruby tasks/ruby_builder.rb name PLATFORM
# FOLDER renames PLATFORM's rubies in FOLDER for this version
# (#name_assets, RubyBuilder.released).
class RubyBuilder
  ROOT = File.expand_path("..", __dir__)

  attr_reader :platform, :host, :sources, :downloads

  # A builder of +platform+'s ruby, or with +opt_in+ of its opt-in ruby.
  def initialize(platform: Outfit::Platform.local, host: Outfit::Platform.local, work: File.join(ROOT, "tmp", "ruby"),
    downloads: DownloadCache.folder, sources: File.join(ROOT, "inputs", "sources.yml"), rubies: BuiltRuby.folder, opt_in: false
  )
    @platform = platform
    @opt_in = opt_in
    @host = host
    @work = work
    @downloads = downloads
    @sources_file = sources
    @sources = YAML.safe_load_file(sources)
    @rubies = rubies
  end

  # Whether +word+, the word after a platform's name in the task's
  # arguments, asks for the platform's opt-in ruby: +optin+ does,
  # and no word asks for its default ruby. Raises Outfit::UsageError
  # for any other word.
  def self.opt_in?(word)
    return false if word.nil?
    return true if word == "optin"

    raise Outfit::UsageError, "#{word} is not a kind of ruby: write optin for the platform's opt-in ruby, or nothing for its default ruby"
  end

  # The builder that `ruby tasks/ruby_builder.rb PLATFORM [optin]` runs,
  # for the +arguments+ after the program's name: this computer's
  # platform without PLATFORM, and its opt-in ruby with +optin+
  # (.opt_in?).
  def self.command(arguments)
    platform = arguments.first ? platform(arguments.first) : Outfit::Platform.local
    new(platform:, opt_in: opt_in?(arguments[1]))
  end

  # A builder of each ruby a release publishes for the platform named
  # +name+: its default ruby, and then its opt-in ruby, which travels in
  # the same artifact of a CI run.
  def self.released(name)
    platform = platform(name)
    [new(platform:), new(platform:, opt_in: true)]
  end

  # Whether this builder builds its platform's opt-in ruby.
  def opt_in?
    @opt_in
  end

  # The Rubies this computer's builds of this platform's ruby compiled
  # and kept, in the folder +rubies+ named (BuiltRuby).
  def built_rubies
    BuiltRuby.new(self, folder: @rubies)
  end

  # The names of the platforms whose computers can build this ruby
  # (Recipe#hosts).
  def hosts
    recipe.hosts
  end

  # What builds this ruby's folder: its platform's recipe, or, for an
  # opt-in ruby that holds no more than the default ruby
  # (Recipe#opt_in_holds_more?), a DefaultCopy of the default ruby.
  def recipe
    own = recipe_class.new(builder: self, build_dir:)
    return own unless @opt_in && !own.opt_in_holds_more?

    DefaultCopy.new(recipe: own, default: RubyBuilder.new(platform:, host:, work: @work, downloads:, sources: @sources_file, rubies: @rubies))
  end

  # Builds the ruby, audits it, and returns the path of its archive,
  # with the release assets that go with it beside it (#assets). A
  # ruby already in the work folder, built from the very inputs this
  # one would be (#key), is returned as it is, and any other is built
  # again, and the output says which and why. Raises LicenseAudit::Failure,
  # and archives nothing, when the ruby breaks the license policy.
  def call
    recipe = self.recipe
    hosts = recipe.hosts
    raise "#{platform} rubies build on #{hosts.join(', ')} only; this is #{host}" unless hosts.include?(host.name)

    key = self.key
    reason = rebuild_reason(key)
    if reason.nil?
      puts "#{label}: reusing #{archive_path}, built from the inputs it would be built from now"
      return archive_path
    end

    puts "#{label}: building, because #{reason}"
    FileUtils.rm_rf(build_dir)
    FileUtils.rm_f(replaced_files)
    FileUtils.mkdir_p(stage)
    recipe.build(stage)
    recipe.verify_hardening(stage)
    RubyDescription.write(stage)
    source_bundle.copy_into(stage, relink: recipe.relink(stage))
    leave_out(stage, readers: recipe.readers)
    license(stage, readers: recipe.readers)
    path = archive
    publish(stage)
    File.write(key_path, key.to_json)
    path
  end

  # What this ruby is built from (Key).
  def key
    Key.new(root: ROOT, describing: "#{@opt_in ? "#{platform.name}'s opt-in ruby" : platform.name} on #{host.name}", toolchain:)
  end

  # What the Ruby this ruby compiles from source is built from
  # (BuiltRuby): fewer inputs than the ruby's.
  def ruby_key
    Key.new(root: ROOT, describing: "#{platform.name}'s Ruby on #{host.name}", toolchain:,
      inputs: BuiltRuby.inputs(platform), left_out: {}, values: { "pins" => BuiltRuby.pins(sources, platform, opt_in: @opt_in) })
  end

  # The versions of the compilers this ruby's build runs (Key.toolchain).
  def toolchain
    Key.toolchain(Key.probes(platform, cc:))
  end

  # The C compiler a macOS or Linux ruby's build runs: the one +env+'s
  # CC names, or else clang on macOS and cc elsewhere.
  def cc(env = ENV)
    env.fetch("CC", platform.name.end_with?("-darwin") ? "clang" : "cc")
  end

  # Why the ruby in the work folder must be built again, as a clause
  # that follows "because", or nil when it is the ruby +key+ names and
  # every file of it is there.
  def rebuild_reason(key)
    absent = [archive_path, *assets.values.map { |name| File.join(@work, name) }].reject { |file| File.file?(file) }
    return "#{File.basename(absent.first)} is not there" unless absent.empty?

    key.mismatch(File.file?(key_path) ? File.read(key_path) : nil)
  end

  # The files a build of this ruby replaces in the work folder: the
  # record of its key, and every file a release could publish for it,
  # the source bundle among them even where this ruby ships none, as an
  # earlier build of it may have.
  def replaced_files
    [key_path, *ReleaseName.assets(ruby_version, platform.name, opt_in: @opt_in).values.map { |name| File.join(@work, name) }]
  end

  # The file beside the archive that records the key the ruby was
  # built from.
  def key_path
    File.join(@work, "#{File.basename(archive_path, '.tar.gz')}.key.json")
  end

  # The archive's path in the work folder.
  def archive_path
    File.join(@work, assets.fetch(:archive))
  end

  # The ruby named +name+: a desktop platform's (Outfit::Platform), or
  # a phone's (Mobile::PLATFORMS), with the targets the license map has it
  # hold (Mobile::Platform#held). Raises Outfit::UsageError for any
  # other name.
  def self.platform(name)
    phone = Mobile::PLATFORMS[name]
    phone ? phone.held : Outfit::Platform.find(name)
  end

  # Whether this is a phone's ruby, or a headset's (Mobile::PLATFORMS).
  def mobile?
    platform.is_a?(Mobile::Platform)
  end

  # The file names of what a release publishes for this ruby, built from
  # Ruby +version+ (by default the version its pin names): its archive,
  # its SPDX SBOM and NOTICES (the same files as the archive's notices/),
  # and the source bundle of what it ships under a license that asks for
  # its source, if it ships any (ReleaseName.assets,
  # LicenseAudit::SourceBundle).
  def assets(version: ruby_version)
    named = ReleaseName.assets(version, platform.name, opt_in: @opt_in)
    source_bundle.empty? ? named.except(:sources) : named
  end

  # The version of Ruby this ruby is built from, as its pin names it
  # (ReleaseName.ruby_version).
  def ruby_version
    ReleaseName.ruby_version(sources)
  end

  # Every asset a release publishes but SHA256SUMS, sorted
  # (RubyBuilder.platform_assets).
  def self.release_assets
    platform_assets.values.flatten.sort
  end

  # The assets a release publishes for each desktop and phone platform,
  # by the platform's name, each list sorted: the #assets of each ruby
  # released for it (RubyBuilder.released). Those a release holds only for
  # a caller that asks for them (ReleaseName::ASKED_FOR) are there when
  # they are among +asked+.
  def self.platform_assets(asked: [])
    ([*Outfit::Platform.names, *Mobile::PLATFORMS.keys] - ReleaseName::ASKED_FOR + asked).to_h do |name|
      [name, released(name).flat_map { |builder| builder.assets.values }.sort]
    end
  end

  # Audits the ruby folder +stage+ against inputs/licenses.yml and
  # writes what it found into +stage+/notices: NOTICES.txt, which names
  # every component and its license and holds every license text, Ruby's
  # LEGAL from the tarball of the Ruby pin among them, and
  # sbom.spdx.json, reading compiled files with +readers+
  # (Outfit::Binary::Readers). Raises LicenseAudit::Failure when the ruby breaks
  # the policy or a component's license text is nowhere, so that no such
  # ruby is ever archived. Returns the audit's Report.
  def license(stage, readers: LicenseAudit.readers)
    origin = LicenseAudit.origin
    source = fetch_pin(sources.fetch("ruby"))
    legal = RubySource.legal(source)
    audit = LicenseAudit.new(platform: platform.name, tree: stage, outfit: origin.commit, readers:, opt_in: @opt_in, legal:, source:, code:)
    report = audit.call
    notices = LicenseAudit::Notices.new(report, origin:, map: audit.map, version: audit.ruby_version, legal:)
    problems = LicenseAudit.problems(report, notices)
    raise LicenseAudit::Failure.new(platform.name, problems) unless problems.empty?

    FileUtils.mkdir_p(File.join(stage, "notices"))
    File.write(File.join(stage, "notices", "NOTICES.txt"), notices.text)
    File.write(File.join(stage, "notices", "sbom.spdx.json"), "#{JSON.pretty_generate(LicenseAudit::Spdx.new(report, origin:, texts: LicenseAudit::Texts.new(audit.map, legal:)).to_h)}\n")
    puts "#{platform}: #{report.owners.size} files in #{report.present.size} components meet the license policy"
    record_unmapped(report.unmapped)
    report
  end

  # What the license audit reads the source files of the ruby's components
  # with, from the pins' archives (LicenseAudit::Code).
  private def code
    LicenseAudit::Code.new(map: YAML.safe_load_file(LicenseAudit::MAP), sources:, fetch: method(:fetch_pin))
  end

  # The record of the paths of Ruby's LEGAL that the license map should
  # name, or no longer name, which the audit of this platform's rubies
  # found, for ruby-issues.yml (RubyIssues::TO_MAP): a line for each.
  def unmapped_path
    File.join(@work, "legal", "#{platform.name}.txt")
  end

  # Says each of +unmapped+ (LicenseAudit::Report#unmapped), and writes
  # them in the record at unmapped_path, which holds none when there are
  # none.
  private def record_unmapped(unmapped)
    FileUtils.rm_f(unmapped_path)
    return if unmapped.empty?

    unmapped.each { |found| puts "#{platform}: to map: #{found}" }
    FileUtils.mkdir_p(File.dirname(unmapped_path))
    File.write(unmapped_path, unmapped.map { |found| "#{found}\n" }.join)
  end

  # What a default ruby's notices say of the files it leaves out
  # (LicenseAudit::LEFT_OUT), before a line for each.
  LEFT_OUT = <<~TEXT
    Outfit's opt-in ruby for this platform holds the files below, and this
    ruby leaves them out: Ruby's LEGAL gives their code a license that
    Outfit's license policy allows only in the opt-in ruby. Each line gives
    a file of Ruby's source and, after a tab, the file of the opt-in ruby
    that is a copy of it.

  TEXT

  # Leaves out of a default ruby in +stage+ each file that its audit
  # finds is a copy of code Ruby's LEGAL lists anew under a license the
  # policy allows only in the opt-in ruby (LicenseAudit#opt_in_only), and
  # writes LicenseAudit::LEFT_OUT, from which the opt-in ruby's build puts
  # them back (DefaultCopy), reading compiled files with +readers+, by the
  # license map +map+. An opt-in ruby leaves nothing out.
  def leave_out(stage, readers: LicenseAudit.readers, map: LicenseAudit::MAP)
    return if @opt_in

    source = fetch_pin(sources.fetch("ruby"))
    audit = LicenseAudit.new(platform: platform.name, tree: stage, map:, outfit: LicenseAudit.origin.commit, readers:, legal: RubySource.legal(source),
      source:)
    left = audit.opt_in_only(audit.call)
    return if left.empty?

    left.each_key { |path| FileUtils.rm(File.join(stage, path)) }
    FileUtils.mkdir_p(File.join(stage, "notices"))
    File.write(File.join(stage, LicenseAudit::LEFT_OUT), LEFT_OUT + left.sort.map { |path, name| "#{name}\t#{path}\n" }.join)
    left.each_key { |path| puts "#{platform}: left out #{path}, which only the opt-in ruby holds" }
  end

  # Writes the release assets beside the archive: copies of the SBOM and
  # NOTICES the ruby carries, and the source bundle.
  private def publish(stage)
    FileUtils.cp(File.join(stage, "notices", "sbom.spdx.json"), File.join(@work, assets.fetch(:sbom)))
    FileUtils.cp(File.join(stage, "notices", "NOTICES.txt"), File.join(@work, assets.fetch(:notices)))
    bundle = source_bundle.write(@work, version: ruby_version, ruby: stage)
    puts "Wrote #{bundle}" if bundle
  end

  # The source of this ruby's components whose licenses ask for it
  # (LicenseAudit::SourceBundle).
  private def source_bundle
    LicenseAudit::SourceBundle.new(platform: platform.name, sources: @sources_file, downloads: @downloads, opt_in: @opt_in)
  end

  # What the build's output calls this ruby: its platform, or its
  # platform's opt-in ruby.
  private def label
    @opt_in ? "#{platform}'s opt-in ruby" : platform.to_s
  end

  # The folder that becomes the ruby archive's top folder.
  def stage
    File.join(build_dir, "stage", top)
  end

  # The archive's top folder, named for its platform alone
  # (ReleaseName.folder), so that what it holds names no release, and
  # every release whose ruby is built from the same files publishes it
  # unchanged.
  def top
    ReleaseName.folder(platform, opt_in: @opt_in)
  end

  # The folder this ruby is built in, which a platform's default and
  # opt-in rubies each have to themselves.
  def build_dir
    File.join(@work, @opt_in ? "#{platform.name}-optin" : platform.name)
  end

  # Downloads +url+ into the download cache, checked against +sha256+,
  # unless a file with that SHA-256 is already there, trying each of
  # +mirrors+ in order when +url+ fails (DownloadCache#fetch).
  def fetch(url, sha256, mirrors: [])
    DownloadCache.new(@downloads).fetch(url, sha256, mirrors:)
  end

  # Downloads the file the inputs/sources.yml pin +pin+ names, as #fetch
  # does, from its url or else from each of its mirrors.
  def fetch_pin(pin)
    fetch(pin.fetch("url"), pin.fetch("sha256"), mirrors: pin.fetch("mirrors", []))
  end

  # The first of +tools+ found on the PATH of +env+, as a full path, or
  # nil. With +windows+, which is true on Windows, a tool is found by its
  # name with .exe too, as the shell finds it.
  def which(*tools, env: ENV, windows: Gem.win_platform?)
    directories = env.fetch("PATH", "").split(File::PATH_SEPARATOR)
    tools.each do |tool|
      directories.each do |directory|
        [tool, *("#{tool}.exe" if windows)].each do |name|
          path = File.join(directory, name)
          return path if File.file?(path) && File.executable?(path)
        end
      end
    end
    nil
  end

  # Unpacks the Zstandard-compressed tarball +archive+ into +into+, with
  # tar's +arguments+ after it (the members to take, or options such as
  # --exclude), with zstd where the computer has it, as GitHub's runners
  # do, or else with 7-Zip's own 7zz, which mise.toml pins, since Linux
  # releases of zstd ship no program. LLVM's release is compressed with a
  # 2 GB window, which zstd reads only with --long=31. The 7z of p7zip,
  # which Ubuntu's runners also carry, is 16.02 and reads no Zstandard, so
  # it is never used here.
  def extract_tar_zst(archive, into, *arguments)
    decompress = zst_decompression(archive)
    statuses = unbundled { Open3.pipeline(decompress, ["tar", "-xf", "-", "-C", into, *arguments]) }
    raise "could not unpack #{arguments.join(' ')} from #{archive}" unless statuses.all?(&:success?)
  end

  # The command that writes the bytes of the Zstandard file +archive+,
  # decompressed, to its standard output, by the tool +env+'s PATH
  # gives (#extract_tar_zst, #which with +windows+). Raises when it
  # gives none.
  def zst_decompression(archive, env: ENV, windows: Gem.win_platform?)
    if (zstd = which("zstd", env:, windows:))
      [zstd, "-dc", "--long=31", archive]
    elsif (seven_zip = which("7zz", env:, windows:))
      [seven_zip, "x", "-so", "-bd", archive]
    else
      raise "unpacking #{archive} needs zstd or 7-Zip's 7zz on PATH"
    end
  end

  # The path the programs #run starts give +file+: the same path.
  # (RubyBuilder::Msys2 gives MSYS2's form.)
  def path(file)
    file
  end

  # Runs a command, echoing it, and raises when it fails. A Hash before
  # the command sets (or, with nil, unsets) variables of its environment,
  # as for Kernel#system. The command runs outside Bundler: under
  # bundle exec rake, RUBYOPT=-rbundler/setup and the BUNDLE_ variables
  # would reach the miniruby that a cross build runs on the build machine,
  # which loads Bundler before it can find rbconfig.
  def run(*command, chdir: ROOT, out: $stdout, err: $stderr)
    env = command.first.is_a?(Hash) ? command.shift : {}
    puts "+ #{command.join(' ')}"
    unbundled { system(env, *command, chdir:, out:, err:, exception: true) }
  end

  # Runs a command outside Bundler, as #run does, and returns its
  # standard output.
  def capture(*command)
    out, status = unbundled { Open3.capture2(*command) }
    raise "#{command.join(' ')} failed" unless status.success?

    out
  end

  # Runs the block with the environment the person's shell had before
  # bundle exec changed it.
  private def unbundled(&)
    Bundler.with_unbundled_env(&)
  end

  # The name of the folder the Ruby library at +ruby+ (a lib/ruby folder)
  # keeps its standard library in, and its gems in gems/ under the same
  # name: RbConfig's ruby_version, such as 4.1.0+5, the one folder there
  # named for a version. A release is named MAJOR.MINOR.0, and a preview
  # or a snapshot of Ruby's master adds its ABI version
  # (include/ruby/internal/abi.h), which two snapshots of one minor need
  # not share. The Ruby's own tree says which it is, so nothing here keeps
  # it a second time.
  def self.ruby_abi(ruby)
    found = Dir.glob(ABI_FOLDER, base: ruby)
    raise "#{ruby} holds no one Ruby standard library: #{found.join(', ')}" unless found.size == 1

    found.first.to_s.delete_suffix("/")
  end

  # The glob of a Ruby library's folder named for its version, in lib/ruby.
  ABI_FOLDER = "[0-9]*.*/"

  # The folder of Ruby's headers in the Ruby installed at +root+,
  # include/ruby-ABI, named as its library's folders are (ruby_abi).
  def self.ruby_headers(root)
    File.join(root, "include", "ruby-#{ruby_abi(File.join(root, 'lib', 'ruby'))}")
  end

  private def recipe_class
    if mobile?
      Mobile::APPLE.include?(platform.name) ? IOS : Android
    elsif platform.windows?
      Windows
    elsif platform.musl?
      Musl
    else
      platform.name.end_with?("-darwin") ? Darwin : Linux
    end
  end

  private def archive
    ReleaseArchive.pack(stage, archive_path, top:)
  end
end

require_relative "ruby_builder/key"
require_relative "ruby_builder/built_ruby"
require_relative "ruby_builder/armor"
require_relative "ruby_builder/gem_repack"
require_relative "ruby_builder/pruning"
require_relative "ruby_builder/ruby_description"
require_relative "ruby_builder/ca_bundle"
require_relative "ruby_builder/hardening"
require_relative "ruby_builder/embedder"
require_relative "ruby_builder/ca_order"
require_relative "ruby_builder/recipe"
require_relative "ruby_builder/default_copy"
require_relative "ruby_builder/unix"
require_relative "ruby_builder/darwin"
require_relative "ruby_builder/linux"
require_relative "ruby_builder/ruby_build"
require_relative "ruby_builder/musl"
require_relative "ruby_builder/msys2"
require_relative "ruby_builder/miniature_extension"
require_relative "ruby_builder/cxx_extension"
require_relative "ruby_builder/gem_dll_extension"
require_relative "ruby_builder/len_width_extension"
require_relative "ruby_builder/spaced_extension"
require_relative "ruby_builder/yjit"
require_relative "ruby_builder/windows_ruby"
require_relative "ruby_builder/windows"
require_relative "ruby_builder/patches"
require_relative "ruby_builder/mobile"
require_relative "ruby_builder/ios"
require_relative "ruby_builder/android"
require_relative "ruby_builder/gmp"
require_relative "ruby_builder/crypt"

if $PROGRAM_NAME == __FILE__
  puts RubyBuilder.command(ARGV).call
end
