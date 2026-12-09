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
require_relative "../lib/fledge/download"
require_relative "../lib/fledge/platform"
require_relative "../lib/fledge/runtimes"
require_relative "../lib/fledge/version"

# Builds a runtime (ADR 109).
#
# On macOS and Linux, a runtime is the launcher in runtime/launcher/,
# compiled against the static libruby of the Ruby the runtime's build
# compiles from source, beside Ruby's own program (bin/ruby, built
# from the same libruby), that Ruby's standard library,
# default gems, and bundled gems, its CA bundle, and the license notices
# of everything it carries. Those launchers link Ruby itself, so each builds
# on its own platform's runner. On Windows, a runtime is the launcher,
# compiled with llvm-mingw, beside Ruby in ruby\, which MSYS2 builds
# from source on Windows, with the notices. Then fledge build, on any
# computer, copies apps into the results.
#
# Before it archives a runtime, the builder audits it (LicenseAudit,
# against runtime/licenses.yml) and refuses to archive one that breaks
# Fledge's license policy. The audit's findings become the
# runtime's notices/NOTICES.txt and notices/sbom.spdx.json, and, beside
# the archive, the release assets that go with it: the SBOM, the
# NOTICES, and the source of the runtime's LGPL libraries.
#
# Every input comes from runtime/sources.yml and is checked against its
# SHA-256. The steps that differ by operating system (building Ruby,
# compiling, stripping, libxcrypt) live in a recipe per OS: Darwin and
# Linux, which share Unix, and Windows. The layout is the one the Unix and Windows
# launcher spikes settled.
#
# What a runtime leaves out follows one rule: an app's Ruby
# code must run as it does under a standard Ruby 4.1, so a runtime
# keeps everything such a Ruby installs that running Ruby code can
# reach (every default and bundled gem, its executables, the gem cache,
# the C extensions, RbConfig.ruby) and prunes only what no running Ruby
# code reads: documentation, man pages, the headers of gems' extensions,
# static and import libraries, and debug information. Ruby's own headers
# stay, since require "mkmf" reads them. Size matters less than that
# rule.
#
# A Linux or Windows platform also has a copyleft runtime (ADR 108),
# which Fledge::Runtimes finds under a name of its own, and which a
# builder made with +copyleft+ builds and audits whole, in a work folder
# of its own.
#
# Run it as rake runtime (or rake "runtime[x64-mingw-ucrt]", and
# rake "runtime[x64-mingw-ucrt,copyleft]" for its copyleft runtime), or
# as ruby tasks/runtime_builder.rb [PLATFORM [copyleft]] in a container
# that has a C toolchain and any Ruby. ruby tasks/runtime_builder.rb name PLATFORM
# FOLDER renames PLATFORM's runtimes in FOLDER for this version
# (#name_assets, RuntimeBuilder.released), and ruby tasks/runtime_builder.rb appimage-runtime FILE
# builds AppImage's runtime into FILE, in Alpine (AppImageRuntime), for
# .github/scripts/glibc-runtime.sh to give a glibc Linux runtime.
class RuntimeBuilder
  ROOT = File.expand_path("..", __dir__)

  # Compiler warnings the launcher must build without. Ruby's headers are
  # included with -isystem, so these apply to Fledge's code only.
  WARNINGS = %w[
    -Wall
    -Wextra
    -Werror
    -Wpedantic
    -Wshadow
    -Wstrict-prototypes
    -Wmissing-prototypes
    -Wformat=2
    -Wconversion
    -Wsign-conversion
  ].freeze

  # The systems whose platforms have a copyleft runtime (ADR 108).
  COPYLEFT_SYSTEMS = %w[linux windows].freeze

  attr_reader :platform, :host, :sources, :downloads

  # A builder of +platform+'s runtime, or with +copyleft+ of its copyleft
  # runtime, which only the platforms of COPYLEFT_SYSTEMS have: any
  # other's raises Fledge::UsageError.
  def initialize(platform: Fledge::Platform.local, host: Fledge::Platform.local, work: File.join(ROOT, "tmp", "runtime"),
    downloads: DownloadCache.folder, sources: File.join(ROOT, "runtime", "sources.yml"), rubies: BuiltRuby.folder, copyleft: false
  )
    if copyleft && !(platform.is_a?(Fledge::Platform) && COPYLEFT_SYSTEMS.include?(platform.os))
      raise Fledge::UsageError, "#{platform} has no copyleft runtime: only the platforms of #{COPYLEFT_SYSTEMS.join(' and ')} have one"
    end

    @platform = platform
    @copyleft = copyleft
    @host = host
    @work = work
    @downloads = downloads
    @sources = YAML.safe_load_file(sources)
    @rubies = rubies
  end

  # Whether +word+, the word after a platform's name in the task's
  # arguments, asks for the platform's copyleft runtime: +copyleft+ does,
  # and no word asks for its default runtime. Raises Fledge::UsageError
  # for any other word.
  def self.copyleft?(word)
    return false if word.nil?
    return true if word == "copyleft"

    raise Fledge::UsageError, "#{word} is not a kind of runtime: write copyleft for the platform's copyleft runtime, or nothing for its default runtime"
  end

  # A builder of each runtime a release publishes for the platform named
  # +name+: its default runtime, and on glibc Linux its copyleft runtime
  # too, which travels in the same artifact of a CI run, since the two
  # have the same inputs. Only a glibc Linux build unpacks the Ruby an
  # earlier build kept (BuiltRuby); a musl Linux or Windows build compiles
  # its Ruby each time, and CI compiles no platform's Ruby twice for two
  # runtimes whose Rubies are the same (#270).
  def self.released(name)
    platform = platform(name)
    copyleft = platform.is_a?(Fledge::Platform) && platform.os == "linux" && !platform.musl?
    [new(platform:), *(new(platform:, copyleft: true) if copyleft)]
  end

  # Whether this builder builds its platform's copyleft runtime.
  def copyleft?
    @copyleft
  end

  # The Rubies this computer's builds of this platform's runtime compiled
  # and kept, in the folder +rubies+ named (BuiltRuby).
  def built_rubies
    BuiltRuby.new(self, folder: @rubies)
  end

  # The names of the platforms whose computers can build this runtime
  # (Recipe#hosts).
  def hosts
    recipe_class.new(builder: self, build_dir:).hosts
  end

  # Builds the runtime, audits it, and returns the path of its archive,
  # with the release assets that go with it beside it (#assets). A
  # runtime already in the work folder, built from the very inputs this
  # one would be (#key), is returned as it is, and any other is built
  # again, and the output says which and why. Raises LicenseAudit::Failure,
  # and archives nothing, when the runtime breaks the license policy.
  def call
    recipe = recipe_class.new(builder: self, build_dir:)
    hosts = recipe.hosts
    raise "#{platform} runtimes build on #{hosts.join(', ')} only; this is #{host}" unless hosts.include?(host.name)

    key = self.key
    reason = rebuild_reason(key)
    if reason.nil?
      puts "#{label}: reusing #{archive_path}, built from the inputs it would be built from now"
      return archive_path
    end

    puts "#{label}: building, because #{reason}"
    FileUtils.rm_rf(build_dir)
    FileUtils.rm_f([key_path, *assets.values.map { |name| File.join(@work, name) }])
    FileUtils.mkdir_p(stage)
    recipe.build(stage)
    recipe.verify_hardening(stage)
    RubyDescription.write(stage)
    source_bundle.copy_into(stage)
    license(stage, readers: recipe.readers)
    path = archive
    publish(stage)
    File.write(key_path, key.to_json)
    path
  end

  # What this runtime is built from (Key).
  def key
    Key.new(root: ROOT, describing: "#{@copyleft ? "#{platform.name}'s copyleft runtime" : platform.name} on #{host.name}", toolchain:)
  end

  # What the Ruby this runtime compiles from source is built from
  # (BuiltRuby): fewer inputs than the runtime's.
  def ruby_key
    Key.new(root: ROOT, describing: "#{platform.name}'s Ruby on #{host.name}", toolchain:,
      inputs: BuiltRuby.inputs(platform), left_out: {}, values: { "pins" => BuiltRuby.pins(sources, platform) })
  end

  # The versions of the compilers this runtime's build runs (Key.toolchain).
  def toolchain
    cc = ENV.fetch("CC", platform.name.end_with?("-darwin") ? "clang" : "cc")
    Key.toolchain(Key.probes(platform, cc:))
  end

  # Why the runtime in the work folder must be built again, as a clause
  # that follows "because", or nil when it is the runtime +key+ names and
  # every file of it is there.
  def rebuild_reason(key)
    absent = [archive_path, *assets.values.map { |name| File.join(@work, name) }].reject { |file| File.file?(file) }
    return "#{File.basename(absent.first)} is not there" unless absent.empty?

    key.mismatch(File.file?(key_path) ? File.read(key_path) : nil)
  end

  # The file beside the archive that records the key the runtime was
  # built from.
  def key_path
    File.join(@work, "#{File.basename(archive_path, Fledge::Runtimes::EXTENSION)}.key.json")
  end

  # The archive's path in the work folder.
  def archive_path
    File.join(@work, Fledge::Runtimes.file_name(platform, copyleft: @copyleft))
  end

  # The runtime named +name+: a desktop platform's (Fledge::Platform), or
  # a mobile one's (Mobile::PLATFORMS, ADR 099), which fledge build does
  # not build apps for yet. Raises Fledge::UsageError for any other name.
  def self.platform(name)
    Mobile::PLATFORMS.fetch(name) { Fledge::Platform.find(name) }
  end

  # Whether this is a mobile runtime (ADR 099).
  def mobile?
    platform.is_a?(Mobile::Platform)
  end

  # The file names of what a release publishes for this runtime at
  # +version+: the runtime archive Fledge::Runtimes downloads, its SPDX
  # SBOM and NOTICES (the same files as the archive's notices/), and the
  # source bundle of its LGPL libraries, if it ships any.
  def assets(version: Fledge::VERSION)
    archive = Fledge::Runtimes.file_name(platform, version:, copyleft: @copyleft)
    base = File.basename(archive, Fledge::Runtimes::EXTENSION)
    described = { runtime: archive, sbom: "#{base}.spdx.json", notices: "#{base}-NOTICES.txt" }
    return described if mobile?

    described.merge(sources: LicenseAudit::Notices.source_bundle(version, platform.name, copyleft: @copyleft))
  end

  # Every asset a release of +version+ publishes but SHA256SUMS, sorted:
  # the #assets of each runtime released for each desktop and mobile
  # platform (RuntimeBuilder.released), and its source bundle only where
  # the platform ships a component whose source Fledge publishes.
  # release.yml checks the release against it.
  def self.release_assets(version: Fledge::VERSION)
    [*Fledge::Platform.names, *Mobile::PLATFORMS.keys].flat_map do |name|
      lgpl = !LicenseAudit::SourceBundle.new(platform: name).components.empty?
      released(name).flat_map { |builder| builder.assets(version:).filter_map { |kind, file| file if kind != :sources || lgpl } }
    end.sort
  end

  # Renames each of this platform's #assets in +folder+ that a release of
  # another version would publish to its name at +version+, and returns
  # the new names. What a runtime holds names no version of Fledge's, so
  # a runtime a run at another version built, which this run takes (the
  # plan's runtime-PLATFORM-from), is this version's under another name.
  def name_assets(folder, version: Fledge::VERSION)
    named = assets(version:)
    assets(version: "VERSION").filter_map do |kind, pattern|
      found = Regexp.new("\\A#{Regexp.escape(pattern).sub('VERSION', '\d[0-9A-Za-z.]*')}\\z")
      old = Dir.children(folder).find { |name| name.match?(found) }
      next unless old && old != named.fetch(kind)

      File.rename(File.join(folder, old), File.join(folder, named.fetch(kind)))
      named.fetch(kind)
    end
  end

  # Audits the runtime folder +stage+ against runtime/licenses.yml and
  # writes what it found into +stage+/notices: NOTICES.txt, which names
  # every component and its license and holds every license text, and
  # sbom.spdx.json, reading compiled files with +readers+
  # (Fledge::Binary::Readers). Raises LicenseAudit::Failure when the runtime breaks
  # the policy or a component's license text is nowhere, so that no such
  # runtime is ever archived. Returns the audit's Report. With +archive+,
  # +stage+ is the Ruby prefix of Fledge's own Ruby archive
  # (RubyArchive), audited and described as that.
  def license(stage, readers: LicenseAudit.readers, archive: false)
    commit = LicenseAudit.commit
    audit = LicenseAudit.new(platform: platform.name, tree: stage, fledge: commit, readers:, archive:, copyleft: @copyleft)
    report = audit.call
    notices = LicenseAudit::Notices.new(report, commit:, map: audit.map, archive:)
    problems = LicenseAudit.problems(report, notices)
    raise LicenseAudit::Failure.new(platform.name, problems) unless problems.empty?

    FileUtils.mkdir_p(File.join(stage, "notices"))
    File.write(File.join(stage, "notices", "NOTICES.txt"), notices.text)
    File.write(File.join(stage, "notices", "sbom.spdx.json"), "#{JSON.pretty_generate(LicenseAudit::Spdx.new(report, commit:).to_h)}\n")
    puts "#{platform}: #{report.owners.size} files in #{report.present.size} components meet the license policy"
    report
  end

  # Writes the release assets beside the archive: copies of the SBOM and
  # NOTICES the runtime carries, and the LGPL source bundle.
  private def publish(stage)
    FileUtils.cp(File.join(stage, "notices", "sbom.spdx.json"), File.join(@work, assets.fetch(:sbom)))
    FileUtils.cp(File.join(stage, "notices", "NOTICES.txt"), File.join(@work, assets.fetch(:notices)))
    bundle = source_bundle.write(@work, version: Fledge::VERSION)
    puts "Wrote #{bundle}" if bundle
  end

  # The source of this runtime's components whose licenses ask for it
  # (LicenseAudit::SourceBundle).
  private def source_bundle
    LicenseAudit::SourceBundle.new(platform: platform.name, downloads: @downloads, copyleft: @copyleft)
  end

  # What the build's output calls this runtime: its platform, or its
  # platform's copyleft runtime.
  private def label
    @copyleft ? "#{platform}'s copyleft runtime" : platform.to_s
  end

  # The folder that becomes the runtime archive's top folder.
  def stage
    File.join(build_dir, "stage", top)
  end

  # The archive's top folder, named for the runtime alone
  # (LicenseAudit.runtime_name): the archive's file name carries the
  # version of the release that publishes it, and what it holds names
  # none, so that every release whose runtime is built from the same
  # files publishes it unchanged (issue 300).
  def top
    LicenseAudit.runtime_name(platform, copyleft: @copyleft)
  end

  # The folder this runtime is built in, which a platform's default and
  # copyleft runtimes each have to themselves.
  def build_dir
    File.join(@work, @copyleft ? "#{platform.name}-copyleft" : platform.name)
  end

  # Downloads +url+ into the download cache, checked against +sha256+,
  # unless a file with that SHA-256 is already there, trying each of
  # +mirrors+ in order when +url+ fails (DownloadCache#fetch).
  def fetch(url, sha256, mirrors: [])
    DownloadCache.new(@downloads).fetch(url, sha256, mirrors:)
  end

  # Downloads the file the runtime/sources.yml pin +pin+ names, as #fetch
  # does, from its url or else from each of its mirrors.
  def fetch_pin(pin)
    fetch(pin.fetch("url"), pin.fetch("sha256"), mirrors: pin.fetch("mirrors", []))
  end

  # The first of +tools+ found on PATH, as a full path, or nil. On
  # Windows a tool is found by its name with .exe too, as the shell
  # finds it.
  def which(*tools)
    directories = ENV.fetch("PATH", "").split(File::PATH_SEPARATOR)
    tools.each do |tool|
      directories.each do |directory|
        [tool, *("#{tool}.exe" if Gem.win_platform?)].each do |name|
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
    decompress = if (zstd = which("zstd"))
      [zstd, "-dc", "--long=31", archive]
    elsif (seven_zip = which("7zz"))
      [seven_zip, "x", "-so", "-bd", archive]
    else
      raise "unpacking #{archive} needs zstd or 7-Zip's 7zz on PATH"
    end
    statuses = unbundled { Open3.pipeline(decompress, ["tar", "-xf", "-", "-C", into, *arguments]) }
    raise "could not unpack #{arguments.join(' ')} from #{archive}" unless statuses.all?(&:success?)
  end

  # The path the programs #run starts give +file+: the same path.
  # (RuntimeBuilder::Msys2 gives MSYS2's form.)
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

  # Puts Fledge's rubygems/defaults/operating_system.rb into the Ruby
  # library at +ruby+ (a lib/ruby folder), replacing any there; see the
  # file's own comment.
  def install_rubygems_defaults(ruby)
    defaults = File.join(ruby, RuntimeBuilder.ruby_abi(ruby), "rubygems", "defaults")
    FileUtils.mkdir_p(defaults)
    FileUtils.cp(File.join(ROOT, "runtime", "rubygems", "operating_system.rb"), defaults)
  end

  private def recipe_class
    if mobile?
      (platform.name == "ios") ? IOS : Android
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

require_relative "runtime_builder/key"
require_relative "runtime_builder/built_ruby"
require_relative "runtime_builder/armor"
require_relative "runtime_builder/gem_repack"
require_relative "runtime_builder/pruning"
require_relative "runtime_builder/ruby_description"
require_relative "runtime_builder/certificates"
require_relative "runtime_builder/system_certificates"
require_relative "runtime_builder/hardening"
require_relative "runtime_builder/recipe"
require_relative "runtime_builder/unix"
require_relative "runtime_builder/darwin"
require_relative "runtime_builder/linux"
require_relative "runtime_builder/ruby_build"
require_relative "runtime_builder/appimage_runtime"
require_relative "runtime_builder/musl"
require_relative "runtime_builder/msys2"
require_relative "runtime_builder/windows_ruby"
require_relative "runtime_builder/windows"
require_relative "runtime_builder/ruby_source"
require_relative "runtime_builder/mobile"
require_relative "runtime_builder/ios"
require_relative "runtime_builder/android"

if $PROGRAM_NAME == __FILE__
  if ARGV.first == "name"
    _, name, folder = ARGV
    abort "usage: ruby tasks/runtime_builder.rb name PLATFORM FOLDER" unless folder
    RuntimeBuilder.released(name).flat_map { |builder| builder.name_assets(folder) }.each { |file| puts "Named #{file}" }
    exit
  end
  if ARGV.first == "appimage-runtime"
    file = ARGV[1] or abort "usage: ruby tasks/runtime_builder.rb appimage-runtime FILE"
    builder = RuntimeBuilder.new
    puts RuntimeBuilder::AppImageRuntime.new(builder:, build_dir: File.join(builder.build_dir, "appimage-runtime")).call(File.expand_path(file))
    exit
  end
  platform = ARGV.first ? RuntimeBuilder.platform(ARGV.first) : Fledge::Platform.local
  puts RuntimeBuilder.new(platform:, copyleft: RuntimeBuilder.copyleft?(ARGV[1])).call
end
