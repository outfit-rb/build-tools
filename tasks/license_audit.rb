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
require_relative "release_name"
require_relative "ruby_source"
require_relative "../patches/lib/series"
require_relative "../lib/outfit/license_policy"
require_relative "../lib/outfit/platform"

# Accounts for everything in a ruby tree and checks it against
# Outfit's license policy (Outfit::LicensePolicy) and the map of what
# ships (inputs/licenses.yml).
#
# A ruby is copied whole into the software that takes it, so whatever
# it carries, whoever passes that software on distributes. The audit derives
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
# Then it writes what the ruby ships with: an SPDX 2.3 SBOM
# (LicenseAudit::Spdx) and a NOTICES file (LicenseAudit::Notices), and,
# for the source its licenses ask for, a source bundle (LicenseAudit::SourceBundle).
#
# Run it as
#   ruby tasks/license_audit.rb --platform x86_64-linux --tree DIR
# against an unpacked ruby. It exits 1 when the tree breaks the policy. With OUTFIT_LLVM
# naming the bin folder of an LLVM, such as the llvm-mingw
# inputs/sources.yml pins, it reads every platform's compiled files with
# LLVM's llvm-objdump and llvm-readobj; without, with this computer's
# objdump, which reads ELF on Linux and ELF and Mach-O on a Mac.
class LicenseAudit
  ROOT = File.expand_path("..", __dir__)
  MAP = File.join(ROOT, "inputs", "licenses.yml")
  SOURCES = File.join(ROOT, "inputs", "sources.yml")

  # Outfit's patches, which every ruby's build applies
  # (RubyBuilder::Patches): the patches submodule.
  PATCHES = File.join(ROOT, "patches")

  # The code of this repository that builds a ruby (the recipes of
  # RubyBuilder), relative to its root, whose snippets of another
  # project's code (Snippet) the audit reads (#snippets). A file of
  # another folder reaches no ruby.
  BUILD_CODE = "tasks/ruby_builder/**/*.rb"

  # What separates two words of a license's name: spaces, or the end of a
  # line followed by the comment leader (such as " * ", "# ", "// ", or
  # ";; ") that starts the next one, as in win32ole.c's "GNU General
  # Public" and " *  License". A blank line ends the name.
  NAME_GAP = %r{(?:[ \t]+|[ \t]*\r?\n[ \t]*(?:(?:/[/*]+|\*+|\#+|;+|%+|--+|>+|\.\.|\|)[ \t]*)?)}

  # Words that name a copyleft license in a text file, whether on one line
  # or wrapped across several.
  COPYLEFT_WORDS = Regexp.new(
    [
      "GNU(?: (?:Lesser|Library|Affero))? General Public License",
      "Eclipse Public License",
      "Mozilla Public License",
      "European Union Public Licen[cs]e",
      "Common Development and Distribution License",
    ].map { |name| name.gsub(" ", NAME_GAP.source) }.push('\b(?:[AL]?GPL)(?:-?v?[123](?:\.[01])?)?\b').join("|"),
  )

  COPYLEFT_BYTES = Regexp.new(COPYLEFT_WORDS.source.b, Regexp::NOENCODING)

  # The largest file whose words the audit reads.
  TEXT_LIMIT = 4_000_000

  attr_reader :platform, :tree, :map, :sources, :opt_in

  # The version of Ruby the audited ruby is built from, as its pin names
  # it (ReleaseName.ruby_version).
  def ruby_version
    ReleaseName.ruby_version(@sources)
  end

  # With +opt_in+, +tree+ is the platform's opt-in ruby, which its
  # notices and SBOM name (ReleaseName.folder).
  #
  # +outfit+ names the commit that built +tree+, for the entries of
  # inputs/licenses.yml whose version is {outfit}: by default the commit
  # of LicenseAudit.origin. +legal+ is the text of Ruby's LEGAL in the
  # source the ruby is built from, every path of which the map's legal
  # parts must name (#check_legal), and +source+ the path of the tarball
  # of that source, whose files tell the code LEGAL lists from code it has
  # dropped. +patches+ is the folder of Outfit's
  # patches, whose series for +platform+ the ruby's build applied, and
  # +root+ the folder of the code that builds it (BUILD_CODE)
  # (#snippets). With +code+, a LicenseAudit::Code, the audit reads the
  # source files the ruby's components are compiled from, and holds each
  # component's entry to what they say (#check_code).
  def initialize(platform:, tree:, map: MAP, sources: SOURCES, outfit: nil, readers: LicenseAudit.readers, opt_in: false, legal: nil,
    source: nil, patches: PATCHES, root: ROOT, code: nil
  )
    @platform = platform
    @patches = patches
    @root = root
    @legal = legal
    @source = source && RubySource::Tarball.new(source)
    @opt_in = opt_in
    @readers = readers
    @code = code
    @tree = File.expand_path(tree)
    @map = YAML.safe_load_file(map)
    @sources = YAML.safe_load_file(sources)
    @outfit = outfit || LicenseAudit.origin.commit
    @facts = @map.fetch("platforms").fetch(platform) { raise ArgumentError, "no platform #{platform} in #{map}" }
    @facts = tree_facts(@facts)
    @violations = []
    @archived = {}
  end

  # The tools the audit reads compiled files with
  # (Outfit::Binary::Readers): LLVM's, in the folder that +env+ gives as
  # OUTFIT_LLVM, or else those of the computer's system, which +windows+
  # and +ruby_platform+ (RUBY_PLATFORM) say it is.
  def self.readers(env: ENV, windows: Gem.win_platform?, ruby_platform: RUBY_PLATFORM)
    llvm = env.fetch("OUTFIT_LLVM", "")
    return Outfit::Binary::Readers.llvm(llvm) unless llvm.empty?

    os = if windows then "windows"
    elsif ruby_platform.include?("darwin") then "darwin"
    else "linux"
    end
    Outfit::Binary::Readers.local(os)
  end

  # The compiled files among +files+, labels and their bytes (LicenseAudit::Binaries).
  def compiled(files)
    Binaries.new(@readers, method(:violate)).in_memory(files)
  end

  # Audits the tree and returns the Report.
  def call
    files = walk
    unmapped = @legal ? check_legal : []
    place(unmapped.grep(LegalMap::Recognized), files)
    inventory = Inventory.new(self)
    components = inventory.map_components
    gems = inventory.gem_components
    ordered = components.reject(&:fallback) + gems + components.select(&:fallback)
    owners = assign(files, ordered)
    binaries = read_binaries(files)
    links = check_links(binaries, files)
    embeds = check_embedded(components, files)
    wholes, within = attribute_legal(ordered, owners, embeds)
    check_binary_ownership(binaries, owners)
    check_macos_floor(binaries)
    check_signatures(binaries, owners, embeds)
    check_pins(components, files)
    texts = CopyleftText.new(self, method(:violate))
    texts.check_files(files, owners, binaries, wholes)
    texts.check_gem_archives(files, owners)
    report = Report.new(platform:, opt_in:, tree:, components: ordered, owners:, binaries:, links:, embeds:, violations: @violations,
      archived: @archived, wholes:, within:, snippets:, unmapped:, credits: {})
    check_snippets(report)
    report = report.with(credits: check_code(report))
    policy = Policy.new(@sources, method(:violate), source: @source, patched:)
    report.present.each { |component| policy.check(component, report) }
    report
  end

  # The files of the audited tree that its platform's default ruby leaves
  # out, by +report+, this audit's Report: each copy (Placement) of code
  # that Ruby's LEGAL lists anew under a license the policy allows only in
  # the opt-in ruby, by its path in the tree, with its path in Ruby's
  # source.
  def opt_in_only(report)
    report.wholes.filter_map { |path, part| [path, @copies[path]] if @copies.key?(path) && Policy.opt_in_only?(LicenseAudit.category(part.license)) }.to_h
  end

  # Everything that keeps the audited tree from shipping, as lines: each
  # of +report+'s violations, each component whose license text +notices+
  # cannot find, each license the ruby holds whose text inputs/licenses.yml's
  # texts doesn't give, which NOTICES.txt could not carry, and each
  # copyright line of a patch's snippet that the notices of the component
  # holding its code don't carry.
  def self.problems(report, notices)
    report.violations.map(&:to_s) + notices.missing.map { |id| "missing-notice: #{id} has no license text in inputs/notices/ or its gem" } +
      notices.missing_texts.map { |id| "missing-text: #{id} has no text in inputs/licenses.yml's texts" } +
      notices.missing_copyrights.map { |snippet, copyright| "missing-copyright: #{snippet.path}: the notices of #{report.holder(snippet).id} carry no #{copyright.inspect}" }
  end

  # The license policy's verdict on an SPDX license expression
  # (Outfit::LicensePolicy): one of Outfit::LicensePolicy::CATEGORIES.
  def self.category(expression)
    Outfit::LicensePolicy.category(expression)
  end

  # Where each of Ruby's own trees in the ruby starts: ruby/ in a
  # Windows ruby, the folder itself on macOS and Linux, and each
  # slice of an iOS ruby's XCFramework, which carries the Ruby that
  # slice runs (inputs/licenses.yml, the platform's prefixes).
  def prefixes
    @prefixes ||= @facts.fetch("prefixes") { [""] }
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
  # (RubyBuilder.ruby_abi). In a tree with no Ruby library, such as an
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
  # (arm64-darwin25 for one built on macOS 26), and Outfit builds the
  # Mac's Ruby on whichever Mac builds the ruby, so a
  # Mac's tree says its own arch and gem_arch, where it holds one; the
  # map's are the ones CI's Mac gives.
  private def tree_facts(facts)
    return facts unless facts.fetch("os") == "darwin"

    found = Dir.glob("lib/ruby/[0-9]*.*/arm64-darwin*", base: tree).map { |path| File.basename(path) }.uniq
    return facts unless found.size == 1

    facts.merge("arch" => found.first, "gem_arch" => found.first.sub(/darwin(?=\d)/, "darwin-"))
  end

  def expand(pattern)
    LicenseAudit.expand(pattern, @facts, prefix: -> { prefix }, abi: -> { abi }, outfit: @outfit)
  end

  # The entries of +map+'s components that describe +platform+'s ruby:
  # those whose platforms name it, without the entries whose opt_in is
  # not +opt_in+: an entry marked opt_in: true
  # describes what only the platform's opt-in ruby holds, one marked
  # opt_in: false what only its default ruby holds, and one with neither
  # both rubies. Each entry has an
  # id of its own, since a pin's move finds the entries it rewrites by id
  # (tasks/pin_move.rb): a map that gives two entries one id is refused.
  def self.entries(map, platform, opt_in: false)
    shared = map.fetch("components").map { |entry| entry.fetch("id") }.tally.select { |_id, count| count > 1 }.keys
    raise ArgumentError, "inputs/licenses.yml gives more than one entry the id #{shared.join(', ')}" if shared.any?

    map.fetch("components").select do |entry|
      entry.fetch("platforms").include?(platform) && entry.fetch("opt_in", opt_in) == opt_in
    end
  end

  # +pattern+ with each token inputs/licenses.yml's patterns may hold
  # replaced: {arch}, {gem_arch}, and {so} from +facts+, the platform's
  # entry in the map's platforms; {prefix} and {abi}, which a tree
  # decides, from +prefix+ and +abi+, each called only when the pattern
  # holds it; and {outfit}, from +outfit+. A pattern that ends in /**
  # matches the files under that folder.
  def self.expand(pattern, facts, prefix:, abi:, outfit:)
    tokens = { "prefix" => prefix, "abi" => abi, "outfit" => -> { outfit } }
    expanded = pattern.gsub(/\{(prefix|arch|gem_arch|so|outfit|abi)\}/) do
      name = Regexp.last_match(1).to_s
      tokens.key?(name) ? tokens.fetch(name).call : facts.fetch(name)
    end
    expanded.end_with?("/**") ? "#{expanded}/*" : expanded
  end

  def matches?(pattern, path)
    File.fnmatch(expand(pattern), path, File::FNM_PATHNAME | File::FNM_EXTGLOB | File::FNM_DOTMATCH)
  end

  # The repository and commit that build a ruby in the checkout at
  # +root+ (Origin.of), which a ruby names, and no release, so that any
  # release whose ruby is built from the same files publishes the same
  # ruby.
  def self.origin(env: ENV, root: ROOT)
    Origin.of(env:, root:)
  end

  # The record that a default ruby's build writes of the files it left
  # out (RubyBuilder#leave_out), which its notices carry for whoever takes
  # the ruby, and which the audit (Placement) and the opt-in ruby's build
  # (RubyBuilder::DefaultCopy) read: a line for each, its path in Ruby's
  # source, a tab, and its path in the opt-in ruby.
  LEFT_OUT = "notices/OPT-IN-ONLY.txt"

  # The files LEFT_OUT's text +text+ lists, by their paths in Ruby's
  # source, with their paths in the opt-in ruby.
  def self.left_out(text)
    text.each_line(chomp: true).filter_map { |line| line.split("\t", 2) if line.include?("\t") }.to_h
  end

  # The files the audit and the build write into a ruby's notices/ about
  # the ruby, which the audit does not audit. Everything else there, the
  # sources SourceBundle copies in among it, belongs to a component like
  # any other file.
  WRITTEN = ["notices/NOTICES.txt", "notices/sbom.spdx.json", LEFT_OUT].freeze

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
    names, error, status = Open3.capture3("unzip", "-Z1", archive)
    raise "unzip could not list #{archive}: #{reason(error)}" unless status.success?

    names.lines.map(&:chomp).reject { |name| name.end_with?("/") }.map do |name|
      entry, error, status = Open3.capture3("unzip", "-p", archive, name, binmode: true)
      raise "unzip could not read #{name} from #{archive}: #{reason(error)}" unless status.success?

      linked.fetch(name) { "#{relative}!#{name}" }.tap { |label| @archived[label] = entry.b }
    end
  end

  # What unzip said on its standard error, as text.
  private def reason(error)
    error.dup.force_encoding(Encoding::UTF_8).scrub.strip
  end

  # Each native library the Android ruby's outfit.links lists, by its
  # entry in the AAR, jni/ABI/NAME, with the first path in the app's Ruby
  # it is linked from as the app starts, lib/ruby/...: Ruby's own
  # extensions, its encodings, and its bundled gems' extensions, which
  # the audit then reads where the app's Ruby has them, so that each
  # belongs to Ruby or to its gem as on a desktop. Ruby's library, which the
  # file links from libdir, is read in the AAR. Empty for every other
  # ruby.
  private def linked
    @linked ||= begin
      links = File.join(tree, "outfit.links")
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
        violate("unaccounted", path, "belongs to no component in inputs/licenses.yml and to no gem")
      end
    end
    owners
  end

  # A component owns the files its patterns match, and the files of its
  # source the ruby carries for its parts (#carried?).
  private def owns?(component, path)
    component.files.any? { |pattern| matches?(pattern, path) } || component.legal.any? { |part| carried?(part, path) }
  end

  # Whether +path+ is a file of Ruby's source that SourceBundle carries in
  # the ruby (SourceBundle::RUBY) for +part+, whose license asks for it.
  private def carried?(part, path)
    name = path.delete_prefix("#{SourceBundle::RUBY}/")
    name != path && LicenseAudit.category(part.license) == :source_in_ruby && part.covers?(name)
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
    by_name = frameworks(files).merge(files.group_by { |path| fold(File.basename(path)) })
    binaries.to_h do |path, binary|
      resolved = binary.needed.to_h do |library|
        next [library, :system] if system.any? { |pattern| pattern.match?(library) }

        local = by_name[fold(File.basename(library.sub(%r{\A@(?:rpath|loader_path|executable_path)/}, "")))]
        violate("unresolved", path, "needs #{library}, which neither the operating system nor the ruby provides") unless local
        [library, local&.max_by { |found| shared_folders(path, found) }]
      end
      check_assemblies(path, binary, files)
      [path, resolved]
    end
  end

  # How many of the folders that lead to +path+ also lead to +other+: of
  # two libraries of one name, such as a phone's ruby has for its targets,
  # a file loads the one of its own target.
  private def shared_folders(path, other)
    path.split("/").zip(other.split("/")).take_while { |mine, its| mine == its }.size
  end

  # The libraries among +files+ that an app's build makes frameworks of, by
  # the framework's name, by which each file that needs one names it: what
  # the outfit.links of each of the iOS ruby's slices lists, a framework's
  # name, a tab, and the library's path in the slice. Empty for every other
  # ruby: a line of the Android ruby's list has three fields.
  private def frameworks(files)
    lists = files & prefixes.map { |prefix| "#{prefix}outfit.links" }
    lists.flat_map { |list| bytes(list).force_encoding(Encoding::UTF_8).lines(chomp: true).map { |line| [list, line.split("\t")] } }
      .filter_map { |list, fields| [fields.first, list.sub("outfit.links", fields.last)] if fields.size == 2 }
      .select { |_name, path| files.include?(path) }.group_by(&:first).transform_values { |found| found.map(&:last) }
  end

  private def check_assemblies(path, binary, files)
    binary.assemblies.each do |assembly|
      directory = File.dirname(path)
      manifest = ["#{directory}/#{assembly}/#{assembly}.manifest", "#{directory}/#{assembly}.manifest"].map { |candidate| candidate.delete_prefix("./") }
      violate("unresolved", path, "names the side-by-side assembly #{assembly}, whose manifest is not in the ruby") if (manifest & files).empty?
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
  # ruby leaves things out that a whole tree holds.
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

  # The files each component's legal parts (LicenseAudit::Part), a gem's
  # among them (Inventory#carried), reach:
  # by path, the part each file is wholly the code of, and the parts
  # compiled into each file with other code. A part reaches only files
  # its component owns or is compiled into, so that a pattern can't give
  # another component's file its license.
  private def attribute_legal(components, owners, embeds)
    wholes = {}
    within = Hash.new { |hash, key| hash[key] = [] }
    components.reject { |component| component.legal.empty? }.each do |component|
      library = component.embedded.flat_map { |entry| entry.fetch("files") }
      reach = owners.select { |path, owner| owner.equal?(component) || embeds.fetch(path, []).include?(component.id) }.keys
      component.legal.each do |part|
        reach.each do |path|
          wholes[path] ||= part if part.files.any? { |pattern| matches?(pattern, path) } || carried?(part, path)
          within[path] << part if part.compiled_into.flat_map { |pattern| (pattern == Part::LIBRARY) ? library : [pattern] }.any? { |pattern| matches?(pattern, path) }
        end
      end
    end
    [wholes, within]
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
  # Refuses a Mach-O that a macOS ruby holds and Outfit's oldest macOS
  # would not load: a pin that raises the deployment target would
  # otherwise raise a floor only a major version may raise.
  private def check_macos_floor(binaries)
    return unless @facts.fetch("os") == "darwin"

    floor = Outfit::Platform::MACOS_MINIMUM
    binaries.each do |path, binary|
      next unless binary.format == :macho

      found = binary.macos_minimum
      next if found && Gem::Version.new(found) <= Gem::Version.new(floor)

      violate("macos-floor", path, "#{found ? "needs macOS #{found}" : 'names no macOS it runs on'}, and a ruby for macOS runs on macOS #{floor} and later")
    end
  end

  private def check_signatures(binaries, owners, embeds)
    @map.fetch("signatures").each do |signature|
      binaries.each_key do |path|
        content = bytes(path)
        next unless signature.fetch("bytes").any? { |needle| content.include?(needle.b) }

        # A signature names its library by id, and by the ids of its
        # other entries (also), one for each platform's file names.
        owner = owners[path]
        next if owner && [signature.fetch("component"), *signature.fetch("also", [])].include?(owner.id) && owner.kind == "shared_library"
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

  # The snippets of other projects' code (Snippet) in what the ruby's
  # build took: the patches it applied (#patch_snippets), and the code
  # that builds it (#build_snippets).
  private def snippets
    patch_snippets + build_snippets
  end

  # The snippets in the patches the ruby's build applied: +platform+'s
  # series of the line of Ruby's patches for the version of Ruby the pins
  # name, and of the line of OpenSSL's patches for the version of OpenSSL
  # its build takes, the phones' pin or else musl-ruby's
  # (RubyBuilder::Patches).
  private def patch_snippets
    openssl = @sources.fetch(Outfit::Platform.names.include?(platform) ? "musl-ruby" : "mobile").fetch("openssl").fetch("version")
    [*series(@patches, ruby_version), *series(File.join(@patches, "openssl"), openssl)].flat_map do |path|
      Snippet.in(File.read(path), path.delete_prefix("#{@patches}/"))
    end
  end

  # The paths of +platform+'s series in the line of +lines+, a folder of
  # lines of patches, for +version+.
  private def series(lines, version)
    line = version[/\A\d+\.\d+/] or raise ArgumentError, "#{version} names no line of patches in #{lines}"
    Series.load(File.join(lines, line), platform).patches
  end

  # The paths of Ruby's source that the Ruby patches the ruby's build
  # applied change, as their diffs' headers name them, each with the
  # first patch that changes it, by its path in the patches folder.
  private def patched
    series(@patches, ruby_version).each_with_object({}) do |patch, found|
      File.read(patch).scan(%r{^(?:---|\+\+\+) [ab]/(\S+)}) { |(path)| found[path] ||= patch.delete_prefix("#{@patches}/") }
    end
  end

  # The snippets in the code that builds rubies (BUILD_CODE) that this
  # ruby's build may have taken: those of a file that no entry of the
  # map lists, which fails every ruby until a person maps it, and of a
  # file that an entry lists for this platform. A file whose entries
  # all list other platforms is code that only their rubies are built
  # with.
  private def build_snippets
    here = LicenseAudit.entries(@map, platform, opt_in:)
    Dir.glob(File.join(@root, BUILD_CODE)).flat_map do |file|
      path = file.delete_prefix("#{@root}/")
      listing = @map.fetch("components").select { |entry| Array(entry["build_files"]).include?(path) }
      next [] unless listing.empty? || listing.intersect?(here)

      Snippet.in(File.read(file), path)
    end
  end

  # Each snippet of another project's code in what the ruby's build took
  # must be held by a component the ruby holds, which lists its file under
  # its license (Report#holder), so that its notice is among the ruby's,
  # and the audit fails every ruby built with a patch or code that adapts
  # another project's code until a person maps that code.
  private def check_snippets(report)
    report.snippets.reject { |snippet| report.holder(snippet) }.each do |snippet|
      violate("snippet", snippet.path, "holds code of another project under #{snippet}, which no component of inputs/licenses.yml that the ruby " \
        "holds lists, among its patches or build files, under that license")
    end
  end

  # What the source files of each component the ruby holds say of copyright
  # and terms (LicenseAudit::Credits), by the component's id, for the ruby's
  # notices. What the map doesn't account for fails the ruby, since its
  # notices would lack the words, or its SBOM the license.
  private def check_code(report)
    code = @code or return {}
    credits = report.present.to_h { |component| [component.id, code.credits(component, platform:, absent: absent_parts(component))] }.compact
    credits.each_value { |found| found.problems.each { |problem| violate(problem.rule, problem.path, problem.message) } }
  end

  # The parts of +component+ that the map lists for other rubies, or for
  # none, but no part it lists for this one: their files are in no file of
  # this ruby.
  private def absent_parts(component)
    entry = LicenseAudit.entries(@map, platform, opt_in:).find { |each| each.fetch("id") == component.id } || {}
    entry.fetch("legal", []).map { |part| Part.from_map(part) }.reject { |part| part.why.nil? && component.legal.any? { |held| held.paths == part.paths } }
  end

  # Ruby's LEGAL lists each path of others' code in its own line, in
  # brackets. Each must be one that a legal part of the map names, on any
  # platform or as code no ruby holds, or one whose terms are those the
  # map gives a license for another path (LegalMap#recognize), under a
  # license the policy allows for a part of this ruby (Policy.refusal),
  # so that a Ruby whose LEGAL lists new code under other terms fails
  # until a person maps its license. The map may name a path LEGAL
  # doesn't list only when Ruby's source (+source+) no longer holds it,
  # as when Ruby moves code; a path LEGAL stops listing while the source
  # still holds it could be under any terms. Returns, for a person to
  # map, the Recognized of each path the map doesn't name, and the
  # Dropped of each path LEGAL and the source no longer hold. A LEGAL the
  # audit can't read (Legal#unreadable) fails whole, since its paths and
  # terms may be other than they read.
  private def check_legal
    legal = Legal.new(@legal)
    reason = legal.unreadable
    return [violate("legal", "LEGAL", "the audit can't read Ruby's LEGAL: #{reason}")].compact if reason

    mapped = LegalMap.new(legal, @map)
    recognized = mapped.unnamed.filter_map do |path|
      mapped.recognize(path) or
        violate("legal", "LEGAL", "Ruby's LEGAL lists #{path}, which no entry's legal in inputs/licenses.yml names, under terms no path it names comes with")
    end
    dropped = (mapped.named - mapped.unlisted - legal.paths).filter_map do |path|
      next LegalMap::Dropped.new(path:) if @source&.listed(path)&.empty?

      violate("legal", "LEGAL", "an entry's legal in inputs/licenses.yml names #{path}, which Ruby's LEGAL doesn't list#{", and Ruby's source holds" if @source}")
    end
    recognized + dropped
  end

  # Gives the code of each path of +recognized+ its license in the files
  # of the ruby that are copies of it (Placement), as a legal part of the
  # map's entry whose legal lists the rest of LEGAL's code. Where the
  # policy refuses that license as a part of this ruby (Policy.refusal),
  # the code may be in no file of the ruby but its copies, which the
  # policy then judges as any part's, and those the default ruby's build
  # left out (LEFT_OUT): what no file is a copy of may be
  # compiled into one, where no build can leave it out, so the audit
  # fails until a person maps it. Without Ruby's source, any of the code
  # may be anywhere.
  private def place(recognized, files)
    placement = @source && Placement.new(recognized, source: @source, files: files.reject { |path| symlink?(path) }, bytes: method(:bytes),
      left_out: File.file?(left_out = File.join(tree, LEFT_OUT)) ? File.read(left_out) : nil)
    @copies = placement&.copies || {}
    recognized.each do |found|
      listing.fetch("legal") << placement.part(found) if placement
      refusal = Policy.refusal(found.license, opt_in:) or next

      unplaced = placement ? placement.remainder(found) : [found.path]
      violate("policy", "LEGAL", "#{found}, and the policy #{refusal}, and no build can leave out what no file of the ruby is a copy of: #{unplaced.join(', ')}") unless unplaced.empty?
    end
  end

  # The map's entry whose legal lists the code of Ruby's LEGAL: another
  # entry's parts are all unlisted.
  private def listing
    @map.fetch("components").select { |entry| entry.key?("legal") }.max_by { |entry| entry.fetch("legal").count { |part| !part["unlisted"] } }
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
require_relative "license_audit/legal"
require_relative "license_audit/legal_map"
require_relative "license_audit/placement"
require_relative "license_audit/origin"
require_relative "license_audit/part"
require_relative "license_audit/policy"
require_relative "license_audit/report"
require_relative "license_audit/snippet"
require_relative "license_audit/violation"
require_relative "license_audit/spdx"
require_relative "license_audit/notices"
require_relative "license_audit/texts"
require_relative "license_audit/source_bundle"
require_relative "license_audit/code"
require_relative "license_audit/cli"

exit LicenseAudit::CLI.new(ARGV).call if $PROGRAM_NAME == __FILE__
