# frozen_string_literal: true

# SPDX-FileComment: Adapted from tasks/license_audit.rb on Fledge's
#   spike/permissive branch (58edf27d27912d062ccfa5c4960533a220c9eb24).
require "digest"
require "find"
require "open3"
require "rubygems"
require "rubygems/package"
require "stringio"
require "yaml"
require "zlib"
require_relative "../lib/fledge/license_policy"
require_relative "../lib/fledge/platform"

# Accounts for everything in a runtime tree and checks it against
# Fledge's license policy (Fledge::LicensePolicy) and the map of what
# ships (runtime/licenses.yml).
#
# A Fledge runtime is copied whole into every app built with it, so
# whatever it carries, the app's developer distributes. The audit derives
# the inventory from the tree itself rather than from what the build
# meant to put there: it walks every file, reads every compiled file's
# links (LicenseAudit::Binaries, with LLVM's tools or the computer's
# own), reads every gem's license from the
# specification the tree holds, and matches the rest against the
# checked-in map. Components that cannot be seen in a file's links, such
# as OpenSSL compiled into openssl.so or Rust's standard library in YJIT,
# come from the map, which names a string that proves each is still
# there at the version it names, so the map cannot quietly go stale.
#
# Then it writes what the runtime ships with: an SPDX 2.3 SBOM
# (LicenseAudit::Spdx) and a NOTICES file (LicenseAudit::Notices), and,
# for the LGPL libraries, a source bundle (LicenseAudit::SourceBundle).
#
# Run it as
#   ruby tasks/license_audit.rb --platform x86_64-linux --tree DIR
# against an unpacked runtime. It exits 1 when the tree breaks the policy. With FLEDGE_LLVM
# naming the bin folder of an LLVM, such as the llvm-mingw
# runtime/sources.yml pins, it reads every platform's compiled files with
# LLVM's llvm-objdump and llvm-readobj; without, with this computer's
# objdump, which reads ELF on Linux and ELF and Mach-O on a Mac.
class LicenseAudit
  ROOT = File.expand_path("..", __dir__)
  MAP = File.join(ROOT, "runtime", "licenses.yml")
  SOURCES = File.join(ROOT, "runtime", "sources.yml")

  # Words that name a copyleft license in a text file.
  COPYLEFT_WORDS = /GNU (?:Lesser |Library |Affero )?General Public License|\b(?:[AL]?GPL)(?:-?v?[123](?:\.[01])?)?\b|Eclipse Public License|Mozilla Public License|European Union Public Licen[cs]e|Common Development and Distribution License/

  COPYLEFT_BYTES = Regexp.new(COPYLEFT_WORDS.source.b, Regexp::NOENCODING)

  # The largest file whose words the audit reads.
  TEXT_LIMIT = 4_000_000

  attr_reader :platform, :tree, :map, :sources, :archive, :copyleft

  # With +archive+, +tree+ is the Ruby prefix of Fledge's own Ruby archive
  # (tasks/ruby_archive.rb), which the audit reads as that build of Ruby
  # whatever the platform's Ruby pin names, and without the files only a
  # runtime holds (LicenseAudit.entries). With +copyleft+, +tree+ is the
  # platform's copyleft runtime (ADR 108), which its notices and SBOM name
  # (LicenseAudit.runtime_name).
  #
  # +fledge+ names the Fledge that built +tree+, for the entries of
  # runtime/licenses.yml whose version is {fledge}: by default the commit
  # that builds (LicenseAudit.commit).
  def initialize(platform:, tree:, map: MAP, sources: SOURCES, fledge: nil, readers: LicenseAudit.readers, archive: false, copyleft: false)
    @platform = platform
    @archive = archive
    @copyleft = copyleft
    @readers = readers
    @tree = File.expand_path(tree)
    @map = YAML.safe_load_file(map)
    @sources = YAML.safe_load_file(sources)
    @fledge = fledge || LicenseAudit.commit
    @facts = @map.fetch("platforms").fetch(platform) { raise ArgumentError, "no platform #{platform} in #{map}" }
    @facts = tree_facts(@facts)
    @violations = []
    @archived = {}
  end

  # The tools the audit reads compiled files with
  # (Fledge::Binary::Readers): LLVM's, in the folder FLEDGE_LLVM names,
  # or else this computer's own.
  def self.readers
    llvm = ENV.fetch("FLEDGE_LLVM", "")
    return Fledge::Binary::Readers.llvm(llvm) unless llvm.empty?

    os = if Gem.win_platform? then "windows"
    elsif RUBY_PLATFORM.include?("darwin") then "darwin"
    else "linux"
    end
    Fledge::Binary::Readers.local(os)
  end

  # The compiled files among +files+, labels and their bytes (LicenseAudit::Binaries).
  def compiled(files)
    Binaries.new(@readers, method(:violate)).in_memory(files)
  end

  # Audits the tree and returns the Report.
  def call
    files = walk
    inventory = Inventory.new(self)
    components = inventory.map_components
    gems = inventory.gem_components
    ordered = components.reject(&:fallback) + gems + components.select(&:fallback)
    owners = assign(files, ordered)
    binaries = read_binaries(files)
    links = check_links(binaries, files)
    embeds = check_embedded(components, files)
    check_binary_ownership(binaries, owners)
    check_macos_floor(binaries)
    check_signatures(binaries, owners, embeds)
    check_pins(components, files)
    texts = CopyleftText.new(self, method(:violate))
    texts.check_files(files, owners, binaries)
    texts.check_gem_archives(files, owners)
    report = Report.new(platform:, copyleft:, tree:, components: ordered, owners:, binaries:, links:, embeds:, violations: @violations,
      archived: @archived)
    policy = Policy.new(@sources, method(:violate))
    report.present.each { |component| policy.check(component, report) }
    report
  end

  # Everything that keeps the audited tree from shipping, as lines: each
  # of +report+'s violations, and each component whose license text
  # +notices+ cannot find, which NOTICES.txt could not carry.
  def self.problems(report, notices)
    report.violations.map(&:to_s) + notices.missing.map { |id| "missing-notice: #{id} has no license text in runtime/notices/ or its gem" }
  end

  # The license policy's verdict on an SPDX license expression
  # (Fledge::LicensePolicy): one of :notice_only, :file_level,
  # :source_offer, :shared_library, or :forbidden.
  def self.category(expression)
    Fledge::LicensePolicy.category(expression)
  end

  # Where each of Ruby's own trees in the runtime starts: ruby/ in a
  # Windows runtime, the folder itself on macOS and Linux, and each
  # slice of an iOS runtime's XCFramework, which carries the Ruby that
  # slice runs (runtime/licenses.yml, the platform's prefixes).
  def prefixes
    @prefixes ||= @facts.fetch("prefixes") { [File.directory?(File.join(tree, "ruby", "lib", "ruby")) ? "ruby/" : ""] }
  end

  # The prefixes as one pattern, which {prefix} stands for.
  def prefix
    (prefixes.size == 1) ? prefixes.first : "{#{prefixes.join(',')}}"
  end

  # The bytes of the file at +path+ in the tree, or of the entry of an
  # archive the audit opened (#walk), named ARCHIVE!ENTRY.
  def bytes(path)
    @archived.fetch(path) { File.binread(File.join(tree, path)) }
  end

  # Whether +path+ is a symbolic link in the tree.
  def symlink?(path)
    !@archived.key?(path) && File.symlink?(File.join(tree, path))
  end

  # The name of the folders the tree's Ruby keeps its standard library
  # and its gems in, such as 4.1.0+5, which {abi} stands for: the one
  # folder of lib/ruby named for a version in the tree's Ruby trees
  # (#prefixes), as the Ruby the tree came from installed it
  # (RuntimeBuilder.ruby_abi). In a tree with no Ruby library, such as an
  # Android library on its own, it is the pattern of any such folder,
  # which then matches none. Raises ArgumentError when the tree holds
  # more than one.
  def abi
    @abi ||= begin
      pattern = "[0-9]*.*"
      found = prefixes.flat_map { |each| Dir.glob("#{pattern}/", base: File.join(tree, each, "lib", "ruby")) }.uniq
      raise ArgumentError, "#{tree} holds more than one Ruby library: #{found.join(', ')}" if found.size > 1

      found.first.to_s.delete_suffix("/").then { |name| name.empty? ? pattern : name }
    end
  end

  # The platform's facts, as the tree holds them. Ruby names its
  # architecture folder for the Darwin of the Mac that built it
  # (arm64-darwin25 for one built on macOS 26), and Fledge builds the
  # Mac's Ruby on whichever Mac builds the runtime or the archive, so a
  # Mac's tree says its own arch and gem_arch, where it holds one; the
  # map's are the ones CI's Mac gives.
  private def tree_facts(facts)
    return facts unless facts.fetch("os") == "darwin"

    found = Dir.glob("lib/ruby/[0-9]*.*/arm64-darwin*", base: tree).map { |path| File.basename(path) }.uniq
    return facts unless found.size == 1

    facts.merge("arch" => found.first, "gem_arch" => found.first.sub(/darwin(?=\d)/, "darwin-"))
  end

  def expand(pattern)
    LicenseAudit.expand(pattern, @facts, prefix: -> { prefix }, abi: -> { abi }, fledge: @fledge)
  end

  # The name of +platform+'s runtime, which no version of Fledge's is
  # part of: its archive's top folder and its SBOM's name. With
  # +copyleft+, the name of the platform's copyleft runtime (ADR 108),
  # which a release publishes beside the default one.
  def self.runtime_name(platform, copyleft: false)
    "fledge-runtime-#{platform}#{'-copyleft' if copyleft}"
  end

  # The entries of +map+'s components that describe +platform+'s
  # runtime, given +sources+, the pins of runtime/sources.yml: those whose
  # platforms name it and whose ruby_build, if any, is or lists the
  # build of Ruby the platform's Ruby pin names (upstream, unless the pin
  # says build: fledge), or, with +archive+, Fledge's own,
  # without the entries marked archive: false, which describe what only
  # a runtime holds (the launcher, AppImage). So a runtime must hold
  # what its build of Ruby compiled in, by that build's own evidence, and
  # a pin that moves from one build to another moves the audit with it.
  # Each entry has an id of
  # its own, since a pin's move finds the entries it rewrites by id
  # (tasks/pin_move.rb): a map that gives two entries one id is refused.
  def self.entries(map, sources, platform, archive: false)
    shared = map.fetch("components").map { |entry| entry.fetch("id") }.tally.select { |_id, count| count > 1 }.keys
    raise ArgumentError, "runtime/licenses.yml gives more than one entry the id #{shared.join(', ')}" if shared.any?

    build = archive ? "fledge" : (sources.dig("ruby", "platforms", platform, "build") || "upstream")
    map.fetch("components").select do |entry|
      entry.fetch("platforms").include?(platform) && Array(entry.fetch("ruby_build", build)).include?(build) &&
        !(archive && entry["archive"] == false)
    end
  end

  # +pattern+ with each token runtime/licenses.yml's patterns may hold
  # replaced: {arch}, {gem_arch}, and {so} from +facts+, the platform's
  # entry in the map's platforms; {prefix} and {abi}, which a tree
  # decides, from +prefix+ and +abi+, each called only when the pattern
  # holds it; and {fledge}, from +fledge+. A pattern that ends in /**
  # matches the files under that folder.
  def self.expand(pattern, facts, prefix:, abi:, fledge:)
    tokens = { "prefix" => prefix, "abi" => abi, "fledge" => -> { fledge } }
    expanded = pattern.gsub(/\{(prefix|arch|gem_arch|so|fledge|abi)\}/) do
      name = Regexp.last_match(1).to_s
      tokens.key?(name) ? tokens.fetch(name).call : facts.fetch(name)
    end
    expanded.end_with?("/**") ? "#{expanded}/*" : expanded
  end

  def matches?(pattern, path)
    File.fnmatch(expand(pattern), path, File::FNM_PATHNAME | File::FNM_EXTGLOB | File::FNM_DOTMATCH)
  end

  # The commit of Fledge that builds: FLEDGE_COMMIT in +env+, which the
  # scripts that build in a container pass in, since the build there runs
  # as another user than the checkout's owner, and git from 2.35.2
  # refuses such a checkout (its safe.directory); or else the HEAD of the
  # checkout at +root+. A runtime names it, and no version of Fledge's,
  # so that the release of any version whose runtime is built from the
  # same files publishes the same runtime (issue 300). Raises when
  # neither tells.
  def self.commit(env: ENV, root: ROOT)
    given = env["FLEDGE_COMMIT"].to_s
    return given unless given.empty?

    out, status = Open3.capture2("git", "-C", root, "rev-parse", "HEAD", err: File::NULL)
    raise "can't tell which commit of Fledge builds: git rev-parse HEAD failed in #{root}, and FLEDGE_COMMIT is not set" unless status.success?

    out.strip
  rescue SystemCallError => e
    raise "can't tell which commit of Fledge builds: #{e.message}, and FLEDGE_COMMIT is not set"
  end

  # The files this audit writes into a runtime's notices/, which it does
  # not audit. Everything else there, the sources SourceBundle copies in
  # among it, belongs to a component like any other file.
  WRITTEN = %w[notices/NOTICES.txt notices/sbom.spdx.json].freeze

  # Every file and symlink in the tree, relative to it, except the
  # notices this audit writes (WRITTEN); and in place of each Android
  # library (an .aar, which is a zip), every file in it, as AAR!ENTRY,
  # since an app ships what the AAR holds, or, for one of Ruby's own
  # extensions there, as the path it has in the app's Ruby (#linked).
  private def walk
    paths = []
    Find.find(tree) do |path|
      relative = path.delete_prefix("#{tree}/")
      next if path == tree || WRITTEN.include?(relative)
      next unless File.file?(path) || File.symlink?(path)

      relative.end_with?(".aar") ? paths.concat(open_archive(relative)) : paths << relative
    end
    paths.sort
  end

  # The entries of the zip archive at +relative+, read with unzip, whose
  # bytes #bytes then returns.
  private def open_archive(relative)
    archive = File.join(tree, relative)
    names, status = Open3.capture2("unzip", "-Z1", archive)
    raise "unzip could not list #{archive}" unless status.success?

    names.lines.map(&:chomp).reject { |name| name.end_with?("/") }.map do |name|
      entry, status = Open3.capture2("unzip", "-p", archive, name, binmode: true)
      raise "unzip could not read #{name} from #{archive}" unless status.success?

      linked.fetch(name) { "#{relative}!#{name}" }.tap { |label| @archived[label] = entry.b }
    end
  end

  # Each native library the Android runtime's fledge.links lists, by its
  # entry in the AAR, jni/ABI/NAME, with the first path in the app's Ruby
  # it is linked from as the app starts, lib/ruby/...: Ruby's own
  # extensions, its encodings, and its bundled gems' extensions, which
  # the audit then reads where the app's Ruby has them, so that each
  # belongs to Ruby or to its gem as on a desktop. Ruby's library, which the
  # file links from libdir, is read in the AAR, as the embedding API linked into
  # it is. Empty for every other runtime.
  private def linked
    @linked ||= begin
      links = File.join(tree, "fledge.links")
      lines = File.file?(links) ? File.readlines(links, chomp: true) : []
      lines.each_with_object({}) do |line, found|
        abi, name, path = line.split("\t")
        found["jni/#{abi}/#{name}"] ||= path.to_s if path.to_s.start_with?("lib/ruby/")
      end
    end
  end

  # Gives each file to the first component whose files match it, and
  # records a violation for each file no component owns.
  private def assign(files, components)
    owners = {}
    files.each do |path|
      owner = components.find { |component| owns?(component, path) }
      if owner
        owners[path] = owner
      else
        violate("unaccounted", path, "belongs to no component in runtime/licenses.yml and to no gem")
      end
    end
    owners
  end

  private def owns?(component, path)
    component.files.any? do |pattern|
      next matches?(pattern, path) unless pattern.is_a?(Hash)

      matches?(pattern.fetch("glob"), path) && bytes(path).include?(pattern.fetch("contains").b)
    end
  end

  private def read_binaries(files)
    archived, local = files.partition { |path| @archived.key?(path) }
    found = Binaries.new(@readers, method(:violate)).on_disk(local.to_h { |path| [path, File.join(tree, path)] })
      .merge(compiled(archived.to_h { |path| [path, @archived.fetch(path)] }))
    files.filter_map { |path| (binary = found[path]) && [path, binary] }.to_h
  end

  # Checks that every shared library a compiled file needs is either the
  # operating system's or a file in the tree, and returns, for each
  # compiled file, what it needs and where each comes from.
  private def check_links(binaries, files)
    system = LicenseAudit.system_libraries(@facts.fetch("os"), map: @map)
    by_name = files.group_by { |path| fold(File.basename(path)) }
    binaries.to_h do |path, binary|
      resolved = binary.needed.to_h do |library|
        next [library, :system] if system.any? { |pattern| pattern.match?(library) }

        local = by_name[fold(File.basename(library.sub(%r{\A@(?:rpath|loader_path|executable_path)/}, "")))]
        violate("unresolved", path, "needs #{library}, which neither the operating system nor the runtime provides") unless local
        [library, local&.first]
      end
      check_assemblies(path, binary, files)
      [path, resolved]
    end
  end

  private def check_assemblies(path, binary, files)
    binary.assemblies.each do |assembly|
      directory = File.dirname(path)
      manifest = ["#{directory}/#{assembly}/#{assembly}.manifest", "#{directory}/#{assembly}.manifest"].map { |candidate| candidate.delete_prefix("./") }
      violate("unresolved", path, "names the side-by-side assembly #{assembly}, whose manifest is not in the runtime") if (manifest & files).empty?
    end
  end

  private def fold(name)
    (@facts.fetch("os") == "windows") ? name.downcase : name
  end

  # The patterns of the shared libraries the operating system +os+
  # provides, by the license map's system_libraries (+map+, the map's
  # parsed YAML).
  def self.system_libraries(os, map: YAML.safe_load_file(MAP))
    map.fetch("system_libraries").fetch(os).map { |source| regexp(source) }
  end

  # The Regexp the license map writes as +source+, /BODY/ with an
  # optional i.
  def self.regexp(source)
    body, flags = source.match(%r{\A/(.*)/([a-z]*)\z}m).captures
    Regexp.new(body, flags.include?("i") ? Regexp::IGNORECASE : 0)
  end

  # Checks that every component the map says is compiled into a file is
  # still there, by its evidence string, and returns, for each file, the
  # components compiled into it. A file the tree lacks is skipped: a
  # runtime leaves things out that a whole tree holds.
  private def check_embedded(components, files)
    embeds = Hash.new { |hash, key| hash[key] = [] }
    components.each do |component|
      component.embedded.each do |entry|
        files.select { |path| entry.fetch("files").any? { |pattern| matches?(pattern, path) } }.each do |path|
          evidence = entry["evidence"]
          if evidence && !bytes(path).include?(evidence.b)
            violate("stale", path, "should hold #{component.name} #{component.version}, but #{evidence.inspect} is not in it")
          else
            embeds[path] << component.id
          end
        end
      end
    end
    embeds
  end

  # A compiled file must be one its owner names as a binary, so that a
  # library nobody reviewed cannot ride in under a broad pattern.
  private def check_binary_ownership(binaries, owners)
    binaries.each_key do |path|
      owner = owners[path] or next
      next if owner.binaries.any? { |pattern| matches?(pattern, path) }

      violate("unlisted-binary", path, "is compiled code (#{binaries[path].format}) that #{owner.id} does not list among its binaries")
    end
  end

  # A copyleft library's code may appear only in its own shared library,
  # or in a file the map says it is linked into (its embedded files),
  # which the policy then judges (LicenseAudit::Policy).
  # Refuses a Mach-O that a macOS runtime holds and Fledge's oldest macOS
  # would not load: a pin that raises the deployment target would
  # otherwise raise a floor only a major version may raise.
  private def check_macos_floor(binaries)
    return unless @facts.fetch("os") == "darwin"

    floor = Fledge::Platform::MACOS_MINIMUM
    binaries.each do |path, binary|
      next unless binary.format == :macho

      found = binary.macos_minimum
      next if found && Gem::Version.new(found) <= Gem::Version.new(floor)

      violate("macos-floor", path, "#{found ? "needs macOS #{found}" : 'names no macOS it runs on'}, and Fledge's macOS apps run on macOS #{floor} and later")
    end
  end

  private def check_signatures(binaries, owners, embeds)
    @map.fetch("signatures").each do |signature|
      binaries.each_key do |path|
        content = bytes(path)
        next unless signature.fetch("bytes").any? { |needle| content.include?(needle.b) }

        # A signature names its library by id.
        owner = owners[path]
        next if owner && owner.id == signature.fetch("component") && owner.kind == "shared_library"
        next if embeds.fetch(path, []).include?(signature.fetch("component"))

        violate("static-copyleft", path, "holds #{signature.fetch('component')}'s code, which may ship only as its own shared library")
      end
    end
  end

  private def check_pins(components, files)
    components.each do |component|
      component.sha256.each do |pattern, sha256|
        files.select { |path| matches?(pattern, path) }.each do |path|
          actual = Digest::SHA256.hexdigest(bytes(path))
          violate("stale", path, "has SHA-256 #{actual}, not the #{sha256} its source pin describes") unless actual == sha256
        end
      end
    end
  end

  private def violate(rule, path, message)
    @violations << Violation.new(rule:, path:, message:)
    nil
  end
end

require_relative "license_audit/binaries"
require_relative "license_audit/component"
require_relative "license_audit/copyleft_text"
require_relative "license_audit/failure"
require_relative "license_audit/inventory"
require_relative "license_audit/policy"
require_relative "license_audit/report"
require_relative "license_audit/violation"
require_relative "license_audit/spdx"
require_relative "license_audit/notices"
require_relative "license_audit/source_bundle"
require_relative "license_audit/cli"

exit LicenseAudit::CLI.new(ARGV).call if $PROGRAM_NAME == __FILE__
