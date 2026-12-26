# frozen_string_literal: true

# SPDX-FileComment: Adapted from test/license_audit_test.rb on Fledge's
#   spike/permissive branch (58edf27d27912d062ccfa5c4960533a220c9eb24).
require_relative "test_helper"
require_relative "support/ios_slices"
require_relative "support/loopback_server"
require_relative "support/license_audit_tree"
require_relative "support/ruby_source_pin"
require_relative "support/ruby_source_tarball"
require_relative "support/zip_archive"
require_relative "../tasks/license_audit"
require_relative "../tasks/ruby_builder"
require "stringio"

# The license audit against small ruby trees shaped like a Linux ruby
# (LicenseAuditTree), checked against the real inputs/licenses.yml. CI
# runs it against the four real rubies and the whole trees they come
# from.
class LicenseAuditTest < Minitest::Test
  include LicenseAuditTree

  parallelize_me!

  PINNED = YAML.safe_load_file(File.expand_path("../inputs/sources.yml", __dir__))
  ZLIB = PINNED.dig("musl-ruby", "zlib", "version")
  # The license map names these versions too, so a bundle built from any
  # other says two versions of one library.
  LIBXCRYPT = PINNED.dig("libxcrypt", "version")
  GMP = PINNED.dig("gmp", "version")

  # The licenses of libxcrypt's code, and those of what GCC links into each
  # program and shared library of a glibc Linux ruby.
  LIBXCRYPT_LICENSE = "LGPL-2.1-or-later AND BSD-2-Clause AND BSD-3-Clause AND LicenseRef-public-domain"
  TOOLCHAIN = "GPL-3.0-or-later WITH GCC-exception-3.1 AND LGPL-2.1-or-later WITH GCC-exception-2.0-note"

  # Writes RubyGems' cache/NAME-VERSION.gem holding +files+, as the tar
  # of metadata.gz and data.tar.gz that RubyGems writes; a path with nil
  # for its bytes is a folder.
  def write_cached_gem(name, version, files)
    data = StringIO.new(+"".b)
    Gem::Package::TarWriter.new(data) do |tar|
      files.each { |path, bytes| bytes ? tar.add_file(path, 0o644) { |io| io.write(bytes) } : tar.mkdir(path, 0o755) }
    end
    gem = StringIO.new(+"".b)
    Gem::Package::TarWriter.new(gem) { |tar| tar.add_file("data.tar.gz", 0o444) { |io| io.write(Zlib.gzip(data.string)) } }
    write("lib/ruby/gems/4.1.0+5/cache/#{name}-#{version}.gem", gem.string)
  end

  def audit
    LicenseAudit.new(platform: "x86_64-linux", tree: @tree, outfit: "0.0.0", opt_in: true, readers: TestReaders.all).call
  end

  def rules(report)
    report.violations.map { |violation| [violation.rule, violation.path] }
  end

  def test_a_runtime_of_permissive_code_and_a_replaceable_lgpl_library_meets_the_policy
    report = audit

    assert_empty report.violations.map(&:to_s)
    assert_equal %w[gem-csv-3.3.5 libxcrypt openssl-macos-linux jdx-ruby-certificates ruby rust-std-macos-linux rust-crates-macos-linux ca-certificates gcc-runtime glibc-startup-x86_64].sort,
      report.present.map(&:id).sort
    assert_equal "lib/libcrypt.so.2", report.links.fetch("lib/libruby.so.4.1.0").fetch("libcrypt.so.2")
    assert_equal :system, report.links.fetch("lib/libruby.so.4.1.0").fetch("libc.so.6")
  end

  def test_each_file_belongs_to_the_most_specific_component
    owners = audit.owners.transform_values(&:id)

    assert_equal "ruby", owners.fetch("lib/ruby/4.1.0+5/set.rb")
    assert_equal "gem-csv-3.3.5", owners.fetch("lib/ruby/gems/4.1.0+5/gems/csv-3.3.5/lib/csv.rb")
    assert_equal "libxcrypt", owners.fetch("lib/libcrypt.so.2")
  end

  # A preview's folders are named for its ABI (4.1.0+5), and a snapshot
  # of Ruby's master may name another (4.1.0+6): the tree says which.
  def test_the_folders_of_rubys_library_are_named_as_the_tree_names_them
    FileUtils.mv(File.join(@tree, "lib/ruby/4.1.0+5"), File.join(@tree, "lib/ruby/4.1.0+6"))
    FileUtils.mv(File.join(@tree, "lib/ruby/gems/4.1.0+5"), File.join(@tree, "lib/ruby/gems/4.1.0+6"))
    report = audit

    assert_empty report.violations.map(&:to_s)
    assert_equal "ruby", report.owners.fetch("lib/ruby/4.1.0+6/set.rb").id
    assert_includes report.present.find { |component| component.id == "gem-csv-3.3.5" }.ships, "lib/ruby/gems/4.1.0+6/gems/csv-3.3.5"
  end

  def test_a_tree_with_two_ruby_libraries_is_refused
    write("lib/ruby/4.0.0/set.rb", "class Set; end\n")

    error = assert_raises(ArgumentError) { audit }
    assert_equal "#{File.expand_path(@tree)} holds more than one Ruby library: 4.0.0/, 4.1.0+5/", error.message
  end

  def test_a_file_no_component_owns_fails
    write("stray.txt", "hello\n")

    assert_includes rules(audit), ["unaccounted", "stray.txt"]
  end

  def test_a_compiled_file_its_component_does_not_list_fails
    write("#{ARCH}/gpl_thing.so", Binaries.elf(needed: %w[libc.so.6]))

    assert_includes rules(audit), ["unlisted-binary", "#{ARCH}/gpl_thing.so"]
  end

  def test_libxcrypt_compiled_into_another_file_fails
    write("bin/ruby", Binaries.elf(needed: %w[libc.so.6], payload: "#{RUST} yescrypt-ROMhash"))

    assert_includes rules(audit), ["static-copyleft", "bin/ruby"]
  end

  # Components no ruby holds, which keep the policy's rules for a
  # program an LGPL library is linked into and for a license that asks
  # for its source (LicenseAudit::Policy) under test: a program whose
  # source is pinned, with an LGPL library compiled into it, and files
  # under the GPL.
  LINKED = {
    "id" => "linked-program",
    "name" => "A program",
    "version" => "1.0",
    "license" => "MIT",
    "kind" => "program",
    "download" => "https://example.com/linked-program",
    "source" => "linked-program",
    "ships" => "tools/linked-program",
    "platforms" => ["x86_64-linux"],
    "files" => ["tools/linked-program"],
    "binaries" => ["tools/linked-program"],
    "embedded" => [{ "files" => ["tools/linked-program"], "evidence" => "linked-program 1.0" }],
  }.freeze
  LINKED_LGPL = {
    "id" => "linked-lgpl",
    "name" => "An LGPL library",
    "version" => "2.0",
    "license" => "LGPL-2.1-only",
    "kind" => "program",
    "download" => "https://example.com/linked-lgpl",
    "source" => "linked-lgpl",
    "ships" => "linked into tools/linked-program",
    "platforms" => ["x86_64-linux"],
    "embedded" => [{ "files" => ["tools/linked-program"], "evidence" => "linked-lgpl 2.0" }],
  }.freeze
  OFFER = {
    "id" => "offer",
    "name" => "Files under the GPL",
    "version" => "3.0",
    "license" => "Zlib AND GPL-2.0-or-later",
    "kind" => "program",
    "download" => "https://example.com/offer",
    "source" => "offer",
    "ships" => "tools/offer/",
    "platforms" => ["x86_64-linux"],
    "files" => ["tools/offer/**"],
  }.freeze
  PINS = %w[linked-program linked-lgpl offer].to_h do |name|
    [name, { "version" => "1.0", "url" => "https://example.com/#{name}.tar.gz", "sha256" => "3" * 64 }]
  end.freeze

  # The audit of the tree with +components+ added to inputs/licenses.yml
  # and PINS to inputs/sources.yml.
  def audit_with(components, opt_in: true, signatures: [])
    Dir.mktmpdir do |directory|
      map = YAML.safe_load_file(LicenseAudit::MAP)
      map.fetch("components").concat(components)
      map.fetch("signatures").concat(signatures)
      File.write(map_path = File.join(directory, "map.yml"), map.to_yaml)
      File.write(sources = File.join(directory, "sources.yml"), YAML.safe_load_file(LicenseAudit::SOURCES).merge(PINS).to_yaml)
      LicenseAudit.new(platform: "x86_64-linux", tree: @tree, map: map_path, sources:, outfit: "0.0.0", opt_in:, readers: TestReaders.all).call
    end
  end

  # An LGPL library may be linked into a program that is not Outfit's
  # own when its source and the program's are both published, so whoever
  # receives it can rebuild the program with another copy of the library.
  def test_an_lgpl_library_linked_into_a_component_whose_source_is_published_passes
    write("tools/linked-program", Binaries.elf(payload: "linked-program 1.0 linked-lgpl 2.0"))
    report = audit_with([LINKED, LINKED_LGPL])

    assert_empty report.violations.map(&:to_s)
    assert_includes report.present.map(&:id), "linked-lgpl"
  end

  # Outfit's build of Ruby has no GMP, so no entry owns a GNU MP DLL on
  # either Windows.
  def test_no_entry_owns_a_gnu_mp_dll_on_either_windows
    dll = "bin/ruby_builtin_dlls/libgmp-10.dll"
    tree = Dir.mktmpdir("license-audit-windows")
    FileUtils.mkdir_p(File.join(tree, "lib/ruby/4.1.0+6"))
    FileUtils.mkdir_p(File.join(tree, File.dirname(dll)))
    File.binwrite(File.join(tree, dll), Binaries.pe(needed: %w[KERNEL32.dll], payload: "GNU MP: Cannot allocate memory"))
    %w[x64-mingw-ucrt aarch64-mingw-ucrt].each do |platform|
      refute LicenseAudit.new(platform:, tree:, outfit: "0.0.0", readers: TestReaders.all).call.owners.key?(dll), platform
    end
  ensure
    FileUtils.rm_rf(tree) if tree
  end

  # MSYS2's recipes build the two DLLs a Windows ruby copies from its
  # environment, and the recipes' repository is under its own BSD-3-Clause
  # notice, which the DLLs' notices carry beside zlib's and libffi's.
  def test_the_notices_of_the_dlls_copied_from_msys2_carry_msys2s_notice
    tree = Dir.mktmpdir("license-audit-windows")
    FileUtils.mkdir_p(File.join(tree, "lib/ruby/4.1.0+6"))
    FileUtils.mkdir_p(File.join(tree, "bin"))
    File.binwrite(File.join(tree, "bin/libz-1.dll"), Binaries.pe(needed: %w[KERNEL32.dll], payload: LicenseEvidence.of("zlib-msys2-dll")))
    File.binwrite(File.join(tree, "bin/libffi-8.dll"), Binaries.pe(needed: %w[KERNEL32.dll], payload: LicenseEvidence.of("libffi-msys2-dll")))
    audit_run = LicenseAudit.new(platform: "x64-mingw-ucrt", tree:, outfit: "0.0.0", readers: TestReaders.all)
    notices = LicenseAudit::Notices.new(audit_run.call, origin: ORIGIN, map: audit_run.map, version: audit_run.ruby_version, legal: LEGAL)
    text = notices.text

    assert_empty notices.missing
    assert_includes text, "License text: zlib/, msys2/, below"
    assert_includes text, "License text: libffi/, msys2/, below"
    assert_equal 1, text.scan("=== msys2/LICENSE\n\nCopyright (c) 2013, Алексей").size
  ensure
    FileUtils.rm_rf(tree) if tree
  end

  # A Windows ruby's openssl.rb holds code that Outfit's patches adapted
  # from jdx/ruby, under BSD-2-Clause, whose notice its NOTICES carries,
  # and whose license its SBOM gives that file, and its OpenSSL holds
  # none.
  def test_a_windows_ruby_lists_the_code_adapted_from_jdx_ruby_in_its_openssl_rb_with_its_notice
    Dir.mktmpdir do |tree|
      {
        "lib/ruby/4.1.0+5/openssl.rb" => %(if ENV["SSL_CERT_FILE"].to_s.empty? && ENV["SSL_CERT_DIR"].to_s.empty?\nend\nrequire 'openssl.so'\n),
      }.each do |path, bytes|
        FileUtils.mkdir_p(File.dirname(File.join(tree, path)))
        File.binwrite(File.join(tree, path), bytes)
      end
      run = LicenseAudit.new(platform: "x64-mingw-ucrt", tree:, outfit: "0.0.0", readers: TestReaders.all)
      report = run.call
      text = LicenseAudit::Notices.new(report, origin: ORIGIN, map: run.map, version: run.ruby_version, legal: LEGAL).text
      adapted = report.present.find { |component| component.id == "jdx-ruby-bundled-cert-file" }

      assert adapted, "the Windows ruby lists jdx/ruby's code"
      assert_equal ["lib/ruby/4.1.0+5/openssl.rb"], report.embedded_in(adapted)
      assert_equal "(Ruby OR BSD-2-Clause) AND BSD-2-Clause", report.license_of("lib/ruby/4.1.0+5/openssl.rb")
      assert_includes text, "License text: jdx-ruby/, below"
      refute report.present.any? { |component| component.id == "jdx-ruby-certificates" }
    end
  end

  # A glibc Linux ruby keeps OpenSSL's libcrypto.a for compiling gems,
  # and the OpenSSL it holds has jdx/ruby's lookup of CA certificates
  # compiled in, so the archive is under jdx/ruby's license too.
  def test_the_libcrypto_a_a_glibc_ruby_keeps_holds_jdx_rubys_code
    write("lib/libcrypto.a", "!<arch>\nx509_def.o/ OpenSSL #{OPENSSL} #{LicenseEvidence.of('jdx-ruby-certificates')}")
    report = audit
    jdx = report.present.find { |component| component.id == "jdx-ruby-certificates" }

    assert_includes report.embedded_in(jdx), "lib/libcrypto.a"
    assert_equal "Apache-2.0 AND CC0-1.0 AND LicenseRef-public-domain AND BSD-2-Clause", report.license_of("lib/libcrypto.a")
  end

  # The patches that x86_64-linux-musl's build applies and that hold
  # jdx/ruby's code as snippets (outfit-rb/patches' 4.1/series.yml and
  # openssl/3.5/series.yml).
  MUSL_SNIPPETS = %w[4.1/openssl-bundled-cert-file-fallback.patch openssl/3.5/system-default-cert-paths.patch].freeze

  # The audit of a musl ruby whose openssl.rb and openssl extension hold
  # jdx/ruby's code, or with +bare+ neither file, against
  # inputs/licenses.yml with the entry jdx-ruby-certificates changed by
  # +change+, and the notices written from it. +root+ holds the code that
  # builds the ruby (LicenseAudit::BUILD_CODE). With +next_lines+, a
  # block, the ruby is built from the lines of patches after those of
  # MUSL_SNIPPETS, and the block changes those patches first.
  def audit_musl(bare: false, root: LicenseAudit::ROOT, next_lines: nil, &change)
    Dir.mktmpdir do |directory|
      tree = File.join(directory, "tree")
      files = {
        "lib/ruby/4.1.0+5/openssl.rb" => %(system_certs = %w[/etc/pki/tls/certs/ca-bundle.crt]\n),
        "lib/ruby/4.1.0+5/x86_64-linux-musl/openssl.so" => Binaries.elf(needed: %w[libc.so.6], payload: "OpenSSL #{OPENSSL} /etc/pki/tls/certs/ca-bundle.crt"),
      }
      files = { "lib/ruby/4.1.0+5/set.rb" => "class Set; end\n" } if bare
      files.each do |path, bytes|
        FileUtils.mkdir_p(File.dirname(File.join(tree, path)))
        File.binwrite(File.join(tree, path), bytes)
      end
      map = YAML.safe_load_file(LicenseAudit::MAP)
      entry = map.fetch("components").find { |component| component.fetch("id") == "jdx-ruby-certificates" }
      change&.call(entry)
      File.write(map_path = File.join(directory, "map.yml"), map.to_yaml)
      lines = next_lines ? next_lines_of_patches(directory, &next_lines) : {}
      run = LicenseAudit.new(platform: "x86_64-linux-musl", tree:, map: map_path, outfit: "0.0.0", readers: TestReaders.all, root:, **lines)
      report = run.call
      [report, LicenseAudit::Notices.new(report, origin: ORIGIN, map: run.map, version: run.ruby_version, legal: LEGAL)]
    end
  end

  # The audit's arguments for a ruby of Ruby 4.2 and OpenSSL 3.6, whose
  # lines of patches in +directory+ are copies of 4.1 and 3.5, as
  # outfit-rb/patches makes a new line, changed by the block, which is
  # given the folder of the patches.
  def next_lines_of_patches(directory)
    patches = File.join(directory, "patches")
    FileUtils.mkdir_p(File.join(patches, "openssl"))
    FileUtils.cp_r(File.join(LicenseAudit::PATCHES, "4.1"), File.join(patches, "4.2"))
    FileUtils.cp_r(File.join(LicenseAudit::PATCHES, "openssl/3.5"), File.join(patches, "openssl/3.6"))
    yield patches
    sources = YAML.safe_load_file(LicenseAudit::SOURCES)
    sources.fetch("ruby")["version"] = "4.2.0-dev"
    sources.fetch("musl-ruby").fetch("openssl")["version"] = "3.6.0"
    File.write(path = File.join(directory, "sources.yml"), sources.to_yaml)
    { sources: path, patches: }
  end

  def snippet_rules(report)
    rules(report).select { |rule, _path| rule == "snippet" }
  end

  # A ruby holds the code that a patch its build applied adapted from
  # another project, as the patch's SPDX snippet says, so the audit
  # fails it until an entry of the map that the ruby holds lists that
  # patch, and the ruby's notices then carry the entry's.
  def test_a_patch_that_holds_another_projects_code_fails_the_ruby_until_an_entry_lists_it
    listed, = audit_musl
    unlisted, = audit_musl { |entry| entry.delete("patches") }

    assert_empty snippet_rules(listed)
    assert_equal MUSL_SNIPPETS.map { |patch| ["snippet", patch] }, snippet_rules(unlisted)
    assert_includes unlisted.violations.map(&:to_s), "snippet: 4.1/openssl-bundled-cert-file-fallback.patch: holds code of another project under " \
      "BSD-2-Clause (Homebrew contributors, Jeff Dickey), which no component of inputs/licenses.yml that the ruby holds lists, among its patches or build files, under that license"
  end

  # An entry that lists the patch accounts for its code only under the
  # snippet's license, and only when the ruby holds it, by its evidence,
  # so that its notices go with the ruby.
  def test_an_entry_accounts_for_a_snippet_only_under_its_license_and_in_a_ruby_that_holds_it
    relicensed, = audit_musl { |entry| entry["license"] = "MIT" }
    bare, = audit_musl(bare: true)

    assert_equal MUSL_SNIPPETS.map { |patch| ["snippet", patch] }, snippet_rules(relicensed)
    assert_equal MUSL_SNIPPETS.map { |patch| ["snippet", patch] }, snippet_rules(bare)
  end

  # outfit-rb/patches starts a line of Ruby's patches, or of OpenSSL's,
  # as a copy of the one before, with no person there to edit a license
  # map, so an entry's patch covers the patch of its name in every line.
  def test_an_entry_covers_the_patches_it_lists_in_a_new_line
    report, notices = audit_musl(next_lines: -> (_patches) {})

    assert_equal %w[4.2/openssl-bundled-cert-file-fallback.patch openssl/3.6/system-default-cert-paths.patch],
      report.snippets.map(&:path).grep(/patch\z/)
    assert_empty snippet_rules(report)
    assert_empty notices.missing_copyrights
  end

  # A new line's patch may come to hold code under another license, or
  # another's copyright, which the entry of the line before doesn't
  # account for.
  def test_a_changed_patch_in_a_new_line_fails_as_in_the_line_before
    change = lambda do |patches|
      ruby = File.join(patches, "4.2/openssl-bundled-cert-file-fallback.patch")
      File.write(ruby, File.read(ruby).sub(/^(.*SnippetCopyrightText:) Jeff Dickey$/, "\\& and Another Author"))
      openssl = File.join(patches, "openssl/3.6/system-default-cert-paths.patch")
      File.write(openssl, File.read(openssl).gsub("License-Identifier: BSD-2-Clause", "License-Identifier: MIT"))
    end
    report, notices = audit_musl(next_lines: change)

    assert_equal [["snippet", "openssl/3.6/system-default-cert-paths.patch"]], snippet_rules(report)
    assert_equal [["4.2/openssl-bundled-cert-file-fallback.patch", "Jeff Dickey and Another Author"]],
      notices.missing_copyrights.map { |snippet, copyright| [snippet.path, copyright] }
  end

  # Ruby's patches and OpenSSL's are apart, so a patch of one that an
  # entry lists says nothing of the other's patch of that name.
  def test_an_entrys_patch_covers_only_rubys_patches_or_only_openssls
    ruby_only, = audit_musl(next_lines: -> (_patches) {}) do |entry|
      entry["patches"] = %w[4.1/openssl-bundled-cert-file-fallback.patch 4.1/system-default-cert-paths.patch]
    end
    openssl_only, = audit_musl(next_lines: -> (_patches) {}) do |entry|
      entry["patches"] = %w[openssl/3.5/openssl-bundled-cert-file-fallback.patch openssl/3.5/system-default-cert-paths.patch]
    end

    assert_equal [["snippet", "openssl/3.6/system-default-cert-paths.patch"]], snippet_rules(ruby_only)
    assert_equal [["snippet", "4.2/openssl-bundled-cert-file-fallback.patch"]], snippet_rules(openssl_only)
  end

  # BSD-2-Clause asks for the very copyright notice, so the notices of
  # the entry that holds a snippet's code carry each copyright line the
  # snippet gives.
  def test_the_notices_of_the_entry_that_holds_a_snippet_carry_its_copyright
    report, notices = audit_musl { |entry| entry["notice"] = "openssl" }
    _report, kept = audit_musl

    assert_empty kept.missing_copyrights
    assert_equal MUSL_SNIPPETS.flat_map { |patch| [[patch, "Homebrew contributors"], [patch, "Jeff Dickey"]] }, notices.missing_copyrights.map { |snippet, copyright| [snippet.path, copyright] }
    assert_includes LicenseAudit.problems(report, notices),
      "missing-copyright: 4.1/openssl-bundled-cert-file-fallback.patch: the notices of jdx-ruby-certificates carry no \"Homebrew contributors\""
  end

  # The audit reads the series of the lines of patches for the versions
  # of Ruby and OpenSSL the pins name, and refuses a version that names
  # no line.
  def test_the_audit_refuses_pins_whose_version_names_no_line_of_patches
    Dir.mktmpdir do |directory|
      sources = YAML.safe_load_file(LicenseAudit::SOURCES)
      sources.fetch("ruby")["version"] = "master"
      File.write(path = File.join(directory, "sources.yml"), sources.to_yaml)

      error = assert_raises(ArgumentError) { LicenseAudit.new(platform: "ios", tree: directory, sources: path, outfit: "0.0.0", readers: TestReaders.all).call }
      assert_equal "master names no line of patches in #{LicenseAudit::PATCHES}", error.message
    end
  end

  # REUSE reads a snippet's tags on any line of the block, after a
  # comment's marker; a block may give several copyright lines, or none,
  # and a file may hold several blocks, or none.
  def test_a_snippet_gives_the_license_and_copyright_lines_of_its_block
    tag = LicenseAudit::Snippet::SPDX
    text = <<~PATCH
      Subject: Two snippets
      #{tag}SnippetBegin
      #{tag}License-Identifier: BSD-2-Clause
      #{tag}SnippetCopyrightText: Homebrew contributors
      #{tag}SnippetCopyrightText: Jeff Dickey
      #{tag}SnippetEnd
      +# #{tag}SnippetBegin
      +# #{tag}SnippetComment: no license
      +# #{tag}SnippetEnd
    PATCH
    snippets = LicenseAudit::Snippet.in(text, "4.1/two.patch")

    assert_equal [["4.1/two.patch", "BSD-2-Clause", ["Homebrew contributors", "Jeff Dickey"]], ["4.1/two.patch", nil, []]], snippets.map { |snippet| snippet.to_h.values }
    assert_equal ["BSD-2-Clause (Homebrew contributors, Jeff Dickey)", "no license (no copyright)"], snippets.map(&:to_s)
    assert_empty LicenseAudit::Snippet.in("Subject: None\n", "4.1/none.patch")
  end

  # The ARM64 ruby holds LLVM's C++ runtime beside ruby.exe, as the
  # libraries MSYS2 built from LLVM's source, with LLVM's license texts and
  # MSYS2's notice; the x64 ruby holds none of it.
  def test_the_arm64_ruby_holds_llvms_cxx_runtime_with_its_license_texts
    tree = Dir.mktmpdir("license-audit-windows")
    FileUtils.mkdir_p(File.join(tree, "lib/ruby/4.1.0+6"))
    FileUtils.mkdir_p(File.join(tree, "bin"))
    dlls = %w[bin/libc++.dll bin/libunwind.dll]
    dlls.each { |dll| File.binwrite(File.join(tree, dll), Binaries.pe(needed: %w[KERNEL32.dll], payload: LicenseEvidence.of("llvm-cxx-runtime-msys2-dll"))) }
    arm = LicenseAudit.new(platform: "aarch64-mingw-ucrt", tree:, outfit: "0.0.0", readers: TestReaders.all)
    report = arm.call
    text = LicenseAudit::Notices.new(report, origin: ORIGIN, map: arm.map, version: arm.ruby_version, legal: LEGAL).text

    assert_equal ["llvm-cxx-runtime-msys2-dll"], dlls.map { |dll| report.owners.fetch(dll).id }.uniq
    assert_empty report.violations.select { |violation| dlls.include?(violation.path) }.map(&:to_s)
    assert_includes text, "License text: llvm/, msys2/, below"
    assert_includes text, "=== llvm/libcxx-LICENSE.TXT\n\n"
    x64 = LicenseAudit.new(platform: "x64-mingw-ucrt", tree:, outfit: "0.0.0", readers: TestReaders.all).call
    assert_equal dlls, dlls.select { |dll| x64.violations.any? { |violation| violation.path == dll } }
  ensure
    FileUtils.rm_rf(tree) if tree
  end

  # An LGPL library may be linked into a program whose source Outfit does
  # not publish when the ruby carries, beside the library's source, the
  # rest of the program's object code, owned by the program's own
  # component, so whoever receives it can link the program again with
  # another copy of the library (LGPL-2.1, section 6(a)).
  def test_an_lgpl_library_linked_into_a_program_whose_object_code_the_ruby_carries_passes
    write("tools/linked-program", Binaries.elf(payload: "linked-program 1.0 linked-lgpl 2.0"))
    objects = "notices/sources/linked-lgpl/relink/tools/linked-program"
    program = LINKED.except("source").merge("files" => ["tools/linked-program", "#{objects}/*"], "binaries" => ["tools/linked-program", "#{objects}/*"])
    without = audit_with([program, LINKED_LGPL])
    write("#{objects}/main.o", Binaries.elf(payload: "main"))
    report = audit_with([program, LINKED_LGPL])

    assert_empty report.violations.map(&:to_s)
    assert_includes without.violations.map { |violation| [violation.rule, violation.path] }, ["policy", "tools/linked-program"]
  end

  # The notices name each file LGPL code was linked into, where the rest
  # of its object code is, and that the recipient may link it again with
  # another build of that code, as they say a shared library may be
  # replaced.
  def test_notices_tell_the_recipient_how_to_link_a_program_again_with_the_lgpl_code_in_it
    write("tools/linked-program", Binaries.elf(payload: "linked-program 1.0 linked-lgpl 2.0"))
    objects = "notices/sources/linked-lgpl/relink/tools/linked-program"
    write("#{objects}/main.o", Binaries.elf(payload: "main"))
    write("notices/sources/linked-lgpl/linked-lgpl-2.0.tar.gz", "pretend source")
    program = LINKED.except("source").merge("files" => ["tools/linked-program", "#{objects}/*"], "binaries" => ["tools/linked-program", "#{objects}/*"])
    source = LINKED_LGPL.merge("id" => "linked-lgpl-source", "name" => "The LGPL library's source", "kind" => "source",
      "files" => ["notices/sources/linked-lgpl/*"], "platforms" => ["x86_64-linux"]).except("embedded")
    report = audit_with([program, LINKED_LGPL, source])
    text = LicenseAudit::Notices.new(report, origin: ORIGIN, map: YAML.safe_load_file(LicenseAudit::MAP), version: "4.1.0", legal: LEGAL).text
    lgpl = text[/^LIBRARIES UNDER THE GNU LESSER.*?(?=^LICENSE TEXTS)/m].to_s

    assert_includes lgpl, "An LGPL library, version 2.0, is licensed under\nLGPL-2.1-only.\n"
    assert_includes lgpl, "\n  tools/linked-program\n"
    assert_includes lgpl, "\n  notices/sources/linked-lgpl/relink/\n"
    assert_includes lgpl, "are in this ruby, in\n\n  notices/sources/linked-lgpl/\n"
    refute_includes lgpl, "The LGPL library's source"
    refute_includes text, "SOURCE THAT OUTFIT PUBLISHES"
  end

  # aarch64-linux's opt-in ruby, built against glibc 2.28, holds glibc's
  # start code in bin/ruby, under the LGPL alone, so the map has it carry
  # glibc's source and bin/ruby's object code, which is Ruby's; its default
  # ruby holds neither.
  def test_aarch64_linuxs_opt_in_ruby_holds_glibcs_start_code_only_beside_bin_rubys_object_code
    Dir.mktmpdir do |tree|
      files = {
        "bin/ruby" => Binaries.elf(needed: %w[libc.so.6], payload: "#{RUST} ruby"),
        "lib/ruby/4.1.0+5/set.rb" => "class Set; end\n",
        "notices/sources/glibc/glibc-2.28-251.el8_10.53.src.rpm" => "pretend glibc",
        "notices/sources/glibc/BUILD.txt" => "how\n",
      }
      files.each do |path, bytes|
        FileUtils.mkdir_p(File.dirname(File.join(tree, path)))
        File.binwrite(File.join(tree, path), bytes)
      end
      audit = -> (opt_in) { LicenseAudit.new(platform: "aarch64-linux", tree:, outfit: "0.0.0", opt_in:, readers: TestReaders.all).call }
      without = audit.call(true)
      FileUtils.mkdir_p(File.join(tree, "notices/sources/glibc/relink/bin/ruby"))
      File.binwrite(File.join(tree, "notices/sources/glibc/relink/bin/ruby/main.o"), Binaries.elf(payload: "main"))
      report = audit.call(true)
      owners = report.owners.transform_values(&:id)

      assert_includes rules(without), ["policy", "bin/ruby"]
      refute_includes rules(report), ["policy", "bin/ruby"]
      assert_equal "ruby", owners.fetch("notices/sources/glibc/relink/bin/ruby/main.o")
      assert_equal "glibc-source", owners.fetch("notices/sources/glibc/glibc-2.28-251.el8_10.53.src.rpm")
      assert_includes report.embedded_in(report.present.find { |component| component.id == "glibc-start-aarch64" }), "bin/ruby"
      refute_includes audit.call(false).present.map(&:id), "glibc-start-aarch64"
    end
  end

  # The C library's start files, which the linker puts into every program
  # (crt1.o or Scrt1.o) and every program and library (crti.o, crtn.o,
  # glibc's libc_nonshared.a), are a package of their own in each Linux
  # ruby, under their license.
  def test_each_linux_ruby_lists_the_c_librarys_start_files_in_its_programs_and_libraries
    expected = {
      ["x86_64-linux", true] => "glibc-startup-x86_64",
      ["aarch64-linux", false] => "glibc-startup-aarch64",
      ["aarch64-linux", true] => "glibc-startup-aarch64-opt-in",
      ["x86_64-linux-musl", false] => "musl-startup",
    }
    expected.each do |(platform, opt_in), id|
      Dir.mktmpdir do |tree|
        { "bin/ruby" => Binaries.elf(needed: %w[libc.so.6]), "lib/ruby/4.1.0+5/#{platform}/etc.so" => Binaries.elf(needed: %w[libc.so.6]) }.each do |path, bytes|
          FileUtils.mkdir_p(File.dirname(File.join(tree, path)))
          File.binwrite(File.join(tree, path), bytes)
        end
        report = LicenseAudit.new(platform:, tree:, outfit: "0.0.0", opt_in:, readers: TestReaders.all).call
        startup = report.present.find { |component| component.id == id }

        assert startup, "#{platform}#{' opt-in' if opt_in} lists #{id}"
        assert_equal ["bin/ruby", "lib/ruby/4.1.0+5/#{platform}/etc.so"], report.embedded_in(startup), id
      end
    end
  end

  # An LGPL library linked into a component whose source Outfit does not
  # publish fails the policy.
  def test_an_lgpl_library_linked_into_a_component_whose_source_is_unpublished_fails
    write("tools/linked-program", Binaries.elf(payload: "linked-program 1.0 linked-lgpl 2.0"))
    report = audit_with([LINKED.except("source"), LINKED_LGPL])

    assert_includes report.violations.map { |violation| [violation.rule, violation.path] }, ["policy", "tools/linked-program"]
  end

  # The GPL asks whoever distributes a binary for its source: a component
  # under it ships only with its source pinned, which Outfit publishes.
  def test_a_component_whose_license_asks_for_its_source_needs_its_source_published
    write("tools/offer/COPYING", "pretend license\n")
    published = audit_with([OFFER])
    unpublished = audit_with([OFFER.except("source")])

    assert_empty published.violations.map(&:to_s)
    assert_includes unpublished.violations.map { |violation| [violation.rule, violation.path] }, ["policy", "tools/offer/COPYING"]
  end

  # docs/contributors/licensing.md allows GPL-2.0-or-later only in the
  # opt-in ruby.
  def test_a_default_ruby_holds_no_component_under_a_license_allowed_only_in_the_opt_in_ruby
    write("tools/offer/COPYING", "pretend license\n")
    default = audit_with([OFFER], opt_in: false)

    assert_includes default.violations.map(&:to_s), "policy: tools/offer/COPYING: offer is Zlib AND GPL-2.0-or-later, which the policy allows only in the opt-in ruby"
  end

  # A gem is judged as a component is: one under CC-BY-2.5 may be in the
  # opt-in ruby and not in the default ruby.
  def test_a_default_ruby_holds_no_gem_under_a_license_allowed_only_in_the_opt_in_ruby
    write_gem("credited", "1.0.0", ["CC-BY-2.5"])

    assert_includes rules(LicenseAudit.new(platform: "x86_64-linux", tree: @tree, outfit: "0.0.0", readers: TestReaders.all).call), ["policy", "lib/ruby/gems/4.1.0+5/gems/credited-1.0.0/LICENSE.txt"]
    refute_includes rules(audit), ["policy", "lib/ruby/gems/4.1.0+5/gems/credited-1.0.0/LICENSE.txt"]
  end

  def test_a_library_neither_the_system_nor_the_runtime_provides_fails
    write("bin/ruby", Binaries.elf(needed: %w[libreadline.so.8 libc.so.6], payload: "GCC: ("))

    assert_includes rules(audit), ["unresolved", "bin/ruby"]
  end

  # A CA bundle is a file, not code, so no evidence string says which
  # one a ruby carries: each entry records the SHA-256 of the bundle its
  # version makes, and the audit refuses any other bytes.
  def test_a_ca_bundle_that_is_not_the_one_its_entry_names_fails
    write("libexec/cert.pem", "## Bundle of CA Root Certificates\n")

    assert_includes rules(audit), ["stale", "libexec/cert.pem"]
  end

  def test_the_bundle_a_windows_runtime_carries_is_pinned_too
    cert = "lib/ruby/4.1.0+6/etc/ssl/cert.pem"
    tree = Dir.mktmpdir("license-audit-windows")
    FileUtils.mkdir_p(File.join(tree, File.dirname(cert)))
    File.write(File.join(tree, cert), "## Bundle of CA Root Certificates\n")

    report = LicenseAudit.new(platform: "x64-mingw-ucrt", tree:, outfit: "0.0.0", readers: TestReaders.all).call

    assert_includes rules(report), ["stale", cert]
  ensure
    FileUtils.rm_rf(tree) if tree
  end

  # Each ruby holds the bundle RubyBuilder::CaBundle makes from the one
  # crate both pins name, which the audit tests write (CaBundles).
  def test_each_ca_bundle_entry_pins_the_sha256_of_the_bundle_its_crate_makes
    entries = YAML.safe_load_file(LicenseAudit::MAP).fetch("components").select { |entry| entry.fetch("id").start_with?("ca-certificates") }
    sources = YAML.safe_load_file(LicenseAudit::SOURCES)
    bundle = Digest::SHA256.hexdigest(CaBundles.pinned)

    assert_equal %w[ca-certificates ca-certificates-windows], entries.map { |entry| entry.fetch("id") }
    entries.each { |entry| assert_equal entry.fetch("files"), entry.fetch("sha256", {}).keys, entry.fetch("id") }
    assert_equal sources.dig("mobile", "ca-certificates"), sources.dig("musl-ruby", "ca-certificates")
    entries.each { |entry| assert_equal [bundle], entry.fetch("sha256").values, entry.fetch("id") }
  end

  def test_a_component_whose_version_changed_fails
    write("#{ARCH}/openssl.so", Binaries.elf(needed: %w[libc.so.6], payload: "OpenSSL 3.6.3 "))

    assert_includes rules(audit), ["stale", "#{ARCH}/openssl.so"]
  end

  OUTFIT_RUST = LicenseEvidence.of("rust-std-macos-linux")

  # The tree of an opt-in glibc Linux ruby that links libxcrypt, with no
  # code of Outfit's in bin/ruby, and the link a gem's -lcrypt finds the
  # library by.
  def write_libxcrypt_tree
    pins = YAML.safe_load_file(File.expand_path("../inputs/sources.yml", __dir__)).fetch("musl-ruby")
    openssl = pins.dig("openssl", "version")
    libyaml = pins.dig("libyaml", "version")
    write("bin/ruby", Binaries.elf(needed: %w[libcrypt.so.2 libc.so.6], payload: "ruby 4.1.0preview1 (revision #{REVISION}) #{OUTFIT_RUST} GCC: (Ubuntu 11.4.0)"))
    write("#{ARCH}/openssl.so", Binaries.elf(needed: %w[libc.so.6], payload: "OpenSSL #{openssl} /etc/pki/tls/certs/ca-bundle.crt"))
    write("#{ARCH}/psych.so", Binaries.elf(needed: %w[libc.so.6], payload: "#{libyaml}\0"))
    write("libexec/cert.pem", CaBundles.pinned)
    FileUtils.ln_s("libcrypt.so.2", File.join(@tree, "lib/libcrypt.so"))
  end

  def opt_in_audit(**)
    run = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, outfit: "0.0.0", opt_in: true, readers: TestReaders.all, **)
    [run, run.call]
  end

  # A symbolic link holds no code, so the LGPL library may own the one a
  # gem's -lcrypt finds it by, as long as it points at the library's own
  # file.
  def test_an_lgpl_library_may_own_a_link_to_its_own_file_and_to_nothing_else
    write_libxcrypt_tree
    _run, report = opt_in_audit

    assert_equal "libxcrypt", report.owners.fetch("lib/libcrypt.so").id
    assert_empty report.violations.map(&:to_s)
    FileUtils.rm_f(File.join(@tree, "lib/libcrypt.so"))
    FileUtils.ln_s("../bin/ruby", File.join(@tree, "lib/libcrypt.so"))
    _run, report = opt_in_audit

    assert_includes rules(report), ["policy", "lib/libcrypt.so"]
  end

  # Ruby names its architecture folder for the Darwin of the Mac that
  # built it (arm64-darwin25 for a Mac that runs macOS 25,
  # arm64-darwin27 for one that runs macOS 27), so the audit of a Mac's
  # ruby reads the folder from the tree, as it reads the ABI's, and the
  # map's extensions are found wherever the build ran.
  def test_a_macs_ruby_is_audited_by_the_architecture_folder_it_holds
    Dir.mktmpdir do |tree|
      %w[zlib.bundle openssl.bundle].each do |name|
        FileUtils.mkdir_p(File.join(tree, "lib/ruby/4.1.0+5/arm64-darwin27"))
        File.binwrite(File.join(tree, "lib/ruby/4.1.0+5/arm64-darwin27", name), Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], payload: "deflate #{ZLIB} "))
      end
      report = LicenseAudit.new(platform: "arm64-darwin", tree:, outfit: "0.0.0", readers: TestReaders.all).call

      assert_includes report.present.map(&:id), "zlib-macos-linux"
      assert_empty rules(report).select { |rule, _path| rule == "unlisted-binary" }
    end
  end

  # A pin's move rewrites the entries inputs/upstreams.yml names by id,
  # so an id names one entry: two builds of one component are two ids,
  # and a move of one cannot rewrite the other.
  # An entry marked opt_in: true describes what only a platform's opt-in
  # ruby holds, and one marked opt_in: false what only its default ruby
  # holds, such as code a default ruby built with another toolchain holds.
  def test_an_entry_only_one_of_a_platforms_rubies_holds_is_left_out_of_the_other
    map = {
      "components" => [
        { "id" => "both", "platforms" => ["x86_64-linux"] },
        { "id" => "opt-in", "platforms" => ["x86_64-linux"], "opt_in" => true },
        { "id" => "default", "platforms" => ["x86_64-linux"], "opt_in" => false },
      ],
    }

    assert_equal %w[both default], LicenseAudit.entries(map, "x86_64-linux").map { |entry| entry.fetch("id") }
    assert_equal %w[both opt-in], LicenseAudit.entries(map, "x86_64-linux", opt_in: true).map { |entry| entry.fetch("id") }
  end

  def test_two_entries_of_one_id_are_refused
    components = [
      { "id" => "openssl", "platforms" => ["x86_64-linux"] },
      { "id" => "openssl", "platforms" => ["x86_64-linux-musl"] },
    ]

    error = assert_raises(ArgumentError) { LicenseAudit.entries({ "components" => components }, "x86_64-linux") }
    assert_includes error.message, "openssl"
  end

  def test_each_entry_of_the_map_has_its_own_id
    ids = YAML.safe_load_file(LicenseAudit::MAP).fetch("components").map { |entry| entry.fetch("id") }

    assert_equal [], ids.tally.select { |_id, count| count > 1 }.keys
  end

  # rv-ruby's bin/ holds the gems' executables beside ruby; each belongs
  # to its gem, so its license is the gem's.
  def test_a_gems_executable_belongs_to_the_gem
    write_gem("rake", "13.3.1", ["MIT"], executables: ["rake"])
    write("bin/rake", "#!/usr/bin/env ruby\nload Gem.bin_path('rake', 'rake')\n")

    assert_equal "gem-rake-13.3.1", audit.owners.fetch("bin/rake").id
  end

  # A gem's .gem in the cache ships too, and can hold files Ruby did not
  # install into the gem's folder.
  def test_optin_text_inside_a_cached_gem_fails_unless_reviewed
    write_cached_gem("csv", "3.3.5", "lib/csv.rb" => "class CSV; end\n", "lib/borrowed.rb" => "# GNU General Public License\n")

    assert_includes rules(audit), ["copyleft-text", "lib/ruby/gems/4.1.0+5/cache/csv-3.3.5.gem!lib/borrowed.rb"]
    refute_includes rules(audit).map(&:last), "lib/ruby/gems/4.1.0+5/cache/csv-3.3.5.gem!lib/csv.rb"
  end

  # Such as the AppleDouble ._csv-3.3.5.gem macOS's tar adds beside a
  # file with extended attributes: the audit cannot see inside it, so it
  # must not pass it.
  def test_a_cached_gem_the_audit_cannot_read_fails
    write("lib/ruby/gems/4.1.0+5/cache/csv-3.3.5.gem", "\x00\x05\x16\x07 not a tar".b)
    write("lib/ruby/gems/4.1.0+5/cache/._csv-3.3.5.gem", ("\x01" * 512).b)

    assert_includes rules(audit), ["unreadable", "lib/ruby/gems/4.1.0+5/cache/csv-3.3.5.gem"]
    assert_includes rules(audit), ["unreadable", "lib/ruby/gems/4.1.0+5/cache/._csv-3.3.5.gem"]
  end

  def test_compiled_or_libxcrypt_code_inside_a_cached_gem_fails
    write_cached_gem("csv", "3.3.5", "lib/csv.so" => Binaries.elf(needed: %w[libc.so.6]), "lib/crypt.c" => "yescrypt-ROMhash")

    assert_includes rules(audit), ["unlisted-binary", "lib/ruby/gems/4.1.0+5/cache/csv-3.3.5.gem!lib/csv.so"]
    assert_includes rules(audit), ["static-copyleft", "lib/ruby/gems/4.1.0+5/cache/csv-3.3.5.gem!lib/crypt.c"]
  end

  def test_a_gem_under_the_gpl_fails
    write_gem("copyleft", "1.0.0", ["GPL-3.0-or-later"])

    assert_includes rules(audit), ["policy", "lib/ruby/gems/4.1.0+5/gems/copyleft-1.0.0/LICENSE.txt"]
  end

  def test_a_gem_that_declares_no_license_fails
    write_gem("mystery", "1.0.0", [])

    assert(audit.violations.any? { |violation| violation.message.include?("gem-mystery-1.0.0 is NOASSERTION") })
  end

  def test_text_that_names_a_optin_license_must_have_been_reviewed
    write("lib/ruby/4.1.0+5/borrowed.rb", "# Licensed under the GNU General Public License, version 3.\n")

    assert_includes rules(audit), ["copyleft-text", "lib/ruby/4.1.0+5/borrowed.rb"]
  end

  # The audit judges every component of a ruby by
  # Outfit::LicensePolicy (test/license_policy_test.rb).
  def test_the_audit_judges_licenses_by_outfits_policy
    assert_equal :notice_only, LicenseAudit.category("Ruby OR BSD-2-Clause")
    assert_equal :notice_only, LicenseAudit.category("MIT")
    assert_equal :forbidden, LicenseAudit.category("AGPL-3.0-or-later")
  end

  # The macOS floor: every Mach-O in a macOS ruby, bin/ruby among them,
  # runs on Outfit's oldest macOS, and the audit refuses a
  # ruby with one that says otherwise.
  def macos_floors(files)
    Dir.mktmpdir("macos-floor") do |tree|
      files.each do |path, bytes|
        FileUtils.mkdir_p(File.dirname(File.join(tree, path)))
        File.binwrite(File.join(tree, path), bytes)
      end
      LicenseAudit.new(platform: "arm64-darwin", tree:, outfit: "0.0.0", readers: TestReaders.all).call
        .violations.select { |violation| violation.rule == "macos-floor" }.map(&:to_s)
    end
  end

  def test_refuses_a_mach_o_that_needs_a_newer_macos_than_the_floor
    assert_empty macos_floors({ "lib/libruby.4.1.dylib" => Binaries.macho, "bin/ruby" => Binaries.macho })
    assert_empty macos_floors({ "lib/libruby.4.1.dylib" => Binaries.macho(minos: "15.0") }), "a file built for a macOS below the floor"
    %w[lib/libruby.4.1.dylib bin/ruby lib/ruby/4.1.0+5/arm64-darwin23/a.bundle].each do |path|
      assert_equal ["macos-floor: #{path}: needs macOS 27.1, and a ruby for macOS runs on macOS 26.0 and later"],
        macos_floors({ path => Binaries.macho(minos: "27.1") })
    end
  end

  def test_a_file_that_is_not_a_mach_o_has_no_macos_floor
    assert_empty macos_floors({ "lib/libruby.4.1.dylib" => Binaries.macho, "lib/libruby-static.a" => "!<arch>\nfoo.o/", "lib/helper.so" => Binaries.elf(needed: %w[libc.so.6]) })
  end

  def test_refuses_a_mach_o_that_names_no_macos_at_all
    assert_equal ["macos-floor: lib/libruby.4.1.dylib: names no macOS it runs on, and a ruby for macOS runs on macOS 26.0 and later"],
      macos_floors({ "lib/libruby.4.1.dylib" => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], platform: "ios") })
  end

  def test_reads_the_libraries_elf_pe_and_mach_o_files_need
    audit = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, outfit: "0.0.0", opt_in: true, readers: TestReaders.all)
    found = audit.compiled({
      "a.so" => Binaries.elf(needed: %w[libc.so.6 libcrypt.so.2]),
      "b.dll" => Binaries.pe(needed: %w[libgmp-10.dll KERNEL32.dll],
        payload: '<dependentAssembly><assemblyIdentity type="win32" name="ruby_builtin_dlls" /></dependentAssembly>'),
      "c.bundle" => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib @rpath/libffi.dylib]),
      "d.a" => "!<arch>\nfoo.o/",
      "e.rb" => "puts 'MZ'\n",
    })

    assert_equal [:elf, %w[libc.so.6 libcrypt.so.2]], [found.fetch("a.so").format, found.fetch("a.so").needed]
    assert_equal [:pe, %w[KERNEL32.dll libgmp-10.dll], ["ruby_builtin_dlls"]], [
      found.fetch("b.dll").format,
      found.fetch("b.dll").needed.sort,
      found.fetch("b.dll").assemblies,
]
    assert_equal [:macho, %w[/usr/lib/libSystem.B.dylib @rpath/libffi.dylib]], [found.fetch("c.bundle").format, found.fetch("c.bundle").needed]
    assert_equal :archive, found.fetch("d.a").format
    refute found.key?("e.rb")
  end

  # Compiled code of a format no tool on the computer reads is still
  # compiled code: the audit says so, and fails, rather than pass it.
  def test_compiled_code_no_tool_here_reads_fails_the_audit
    readers = Outfit::Binary::Readers.new(commands: TestReaders.all.commands.slice(:elf), install: "Set OUTFIT_LLVM.")
    write("#{ARCH}/stray.bundle", Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib]))

    report = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, outfit: "0.0.0", opt_in: true, readers:).call

    assert_includes rules(report), ["unreadable", "#{ARCH}/stray.bundle"]
  end

  def test_writes_an_spdx_sbom_that_accounts_for_every_file_and_link
    report = audit
    sbom = LicenseAudit::Spdx.new(report, origin: ORIGIN, created: Time.utc(2026, 10, 26)).to_h
    files = sbom.fetch("files").to_h { |file| [file.fetch("fileName"), file] }
    libruby = files.fetch("./lib/libruby.so.4.1.0").fetch("SPDXID")
    relationships = sbom.fetch("relationships").map { |relationship| relationship.values_at("spdxElementId", "relationshipType", "relatedSpdxElement") }

    assert_equal "SPDX-2.3", sbom.fetch("spdxVersion")
    assert_equal report.owners.keys.sort.map { |path| "./#{path}" }, files.keys
    assert(files.each_value.all? { |file| file.fetch("checksums").map { |checksum| checksum.fetch("algorithm") } == %w[SHA1 SHA256] })
    assert_includes relationships, [libruby, "DYNAMIC_LINK", files.fetch("./lib/libcrypt.so.2").fetch("SPDXID")]
    assert_includes relationships, [libruby, "STATIC_LINK", "SPDXRef-Package-rust-std-macos-linux"]
    assert_equal LIBXCRYPT_LICENSE, sbom.fetch("packages").find { |package| package["name"].start_with?("libxcrypt") }.fetch("licenseConcluded")
  end

  # A file is distributed under the license of the component that owns
  # it and those of the components compiled into it, and the ruby under
  # those of everything it holds.
  def test_the_sbom_gives_each_file_the_licenses_of_the_code_in_it
    report = audit
    sbom = LicenseAudit::Spdx.new(report, origin: ORIGIN, created: Time.utc(2026, 12, 12)).to_h
    files = sbom.fetch("files").to_h { |file| [file.fetch("fileName"), file.fetch("licenseConcluded")] }
    ruby = sbom.fetch("packages").find { |package| package.fetch("SPDXID") == LicenseAudit::Spdx::RUBY_ID }

    refute_includes files.values, "NOASSERTION"
    assert_equal "Ruby OR BSD-2-Clause", files.fetch("./lib/ruby/4.1.0+5/set.rb")
    assert_equal "#{LIBXCRYPT_LICENSE} AND #{TOOLCHAIN}", files.fetch("./lib/libcrypt.so.2")
    assert_equal "(Ruby OR BSD-2-Clause) AND #{TOOLCHAIN} AND Apache-2.0 AND CC0-1.0 AND LicenseRef-public-domain AND BSD-2-Clause", files.fetch("./#{ARCH}/openssl.so")
    assert_equal Outfit::LicensePolicy.all_of(report.present.map { |component| report.license_declared(component) }), ruby.fetch("licenseDeclared")
    assert_equal ruby.fetch("licenseDeclared"), ruby.fetch("licenseConcluded")
  end

  # A package's licenseInfoFromFiles lists license identifiers, and SPDX
  # expressions that use an exception only after WITH, so an exception
  # never stands alone in the SBOM.
  def test_the_sboms_license_fields_hold_licenses_never_an_exception_alone
    sbom = LicenseAudit::Spdx.new(audit, origin: ORIGIN, created: Time.utc(2026, 12, 12)).to_h
    listed = sbom.fetch("packages").flat_map { |package| package.fetch("licenseInfoFromFiles", []) }

    assert_includes listed, "LGPL-2.1-or-later"
    assert_empty listed.grep(/exception/i)
    assert_includes sbom.fetch("files").map { |file| file.fetch("licenseConcluded") }, "#{LIBXCRYPT_LICENSE} AND #{TOOLCHAIN}"
  end

  # An audit of the tree with what the source files of its components say
  # (LicenseAudit::Code), where crypto/a.c of OpenSSL's archive has the text
  # +text+, and every other file of an archive none; and its notices.
  def audit_reading(text)
    Dir.mktmpdir do |folder|
      openssl, other = [["openssl"], RubySourceTarball::MAP.fetch("code").keys].map do |names|
        File.join(folder, "#{names.size}.tar.gz").tap do |path|
          RubySourceTarball.pin(path, "source", RubySourceTarball.files(names).merge(names.one? ? { "crypto/a.c" => text } : {}), File.join(folder, "downloads"))
        end
      end
      code = LicenseAudit::Code.new(map: RubySourceTarball::MAP, sources: PINNED, fetch: -> (pin) { pin.fetch("url").include?("openssl") ? openssl : other })
      run = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, outfit: "0.0.0", opt_in: true, readers: TestReaders.all, code:)
      report = run.call
      [report, LicenseAudit::Notices.new(report, origin: ORIGIN, map: run.map, version: run.ruby_version, legal: LEGAL)]
    end
  end

  # The notices list the copyright lines of the source files, under the
  # license the files give, and the words that give it.
  def test_the_notices_carry_the_copyright_lines_and_terms_of_the_source_files
    report, notices = audit_reading("/* Copyright 2001 Ada\n * #{LicenseAudit::Snippet::SPDX}License-Identifier: CC0-1.0 */\nint a;\n/* Copyright 2002 Bo\n * Adapted from the public domain code by D. Bernstein from SUPERCOP. */\n")
    text = notices.text

    assert_equal ["terms: crypto/a.c:1"], report.violations.map { |violation| "#{violation.rule}: #{violation.path}" }
    assert_includes text, "OpenSSL, compiled into Ruby's openssl extension, with its headers and static libraries for compiling gems\n" \
      "  Apache-2.0 AND CC0-1.0 AND LicenseRef-public-domain\n    Copyright 2001 Ada\n  LicenseRef-public-domain\n    Copyright 2002 Bo\n"
    assert_includes text, "=== LicenseRef-public-domain, in source files\n\nAdapted from the public domain code by D. Bernstein from SUPERCOP.\n"
  end

  def test_a_source_file_under_a_license_its_component_lacks_fails_the_ruby
    report, notices = audit_reading("/* #{LicenseAudit::Snippet::SPDX}License-Identifier: MIT */\n")

    assert_equal ["license: crypto/a.c:1: is under MIT, which the entry openssl-macos-linux doesn't give it"], LicenseAudit.problems(report, notices)
  end

  def test_notices_of_components_whose_files_state_no_copyright_have_no_list_of_lines
    refute_includes audit_reading("int a;\n").last.text, "COPYRIGHT LINES"
  end

  # The license map with +legal+ as the code of others that Ruby's entry
  # holds (inputs/licenses.yml, legal), in a file of the test's own.
  def map_with_legal(legal)
    map = YAML.safe_load_file(LicenseAudit::MAP)
    map.fetch("components").find { |entry| entry.fetch("id") == "ruby" }["legal"] = legal
    "#{@tree}-licenses.yml".tap { |path| File.write(path, YAML.dump(map)) }
  end

  def audit_with_legal(legal, opt_in: true, text: nil, source: nil)
    LicenseAudit.new(platform: "x86_64-linux", tree: @tree, map: map_with_legal(legal), outfit: "0.0.0", opt_in:, readers: TestReaders.all,
      legal: text, source:).call
  end

  # The audit of a ruby built from a tarball of Ruby's source holding
  # +files+, by path, whose LEGAL is +text+, with +legal+ as the map's.
  def audit_with_source(legal, text, files, opt_in: true)
    Dir.mktmpdir do |folder|
      RubySourceTarball.write(folder, files.merge("LEGAL" => text))
      audit_with_legal(legal, opt_in:, text:, source: File.join(folder, "ruby.tar.gz"))
    end
  end

  ONIGMO = { "paths" => ["regcomp.c", "regexec.c"], "license" => "BSD-2-Clause", "compiled_into" => ["library"] }.freeze
  DID_YOU_MEAN = { "paths" => ["lib/did_you_mean"], "license" => "MIT", "files" => ["{prefix}lib/ruby/{abi}/did_you_mean{.rb,/**/*}"] }.freeze
  WIN32 = {
    "paths" => ["win32/win32.c"],
    "license" => "GPL-1.0-or-later OR Artistic-1.0-Perl",
    "compiled_into" => ["library"],
    "platforms" => ["x64-mingw-ucrt"],
  }.freeze
  BENCHMARKS = { "paths" => ["benchmark/so_array.rb"], "why" => "Ruby's benchmarks, which Ruby doesn't install" }.freeze

  # Code Ruby's LEGAL lists under terms of its own adds its license to
  # each file it is compiled into, gives its license to each file that
  # is wholly its own, and adds it to Ruby's package; code of another
  # platform's ruby, or that no ruby holds, adds nothing.
  def test_the_code_rubys_legal_lists_carries_its_own_license
    write("lib/ruby/4.1.0+5/did_you_mean.rb", "module DidYouMean; end\n")
    report = audit_with_legal([ONIGMO, DID_YOU_MEAN, WIN32, BENCHMARKS])
    sbom = LicenseAudit::Spdx.new(report, origin: ORIGIN, created: Time.utc(2026, 12, 12)).to_h
    ruby = sbom.fetch("packages").find { |package| package.fetch("SPDXID") == "SPDXRef-Package-ruby" }

    assert_empty report.violations.map(&:to_s)
    assert_includes report.license_of("lib/libruby.so.4.1.0").split(" AND "), "BSD-2-Clause"
    assert_equal "MIT", report.license_of("lib/ruby/4.1.0+5/did_you_mean.rb")
    assert_equal "Ruby OR BSD-2-Clause", report.license_of("lib/ruby/4.1.0+5/set.rb")
    assert_equal "(Ruby OR BSD-2-Clause) AND BSD-2-Clause AND MIT", ruby.fetch("licenseDeclared")
    refute_includes sbom.to_s, "Artistic"
    notices = LicenseAudit::Notices.new(report, origin: ORIGIN, map: YAML.safe_load_file(map_with_legal([])), version: "4.1.0", legal: LEGAL).text
    assert_includes notices, "License: (Ruby OR BSD-2-Clause) AND BSD-2-Clause AND MIT\n"
  end

  # inputs/licenses.yml gives the code Ruby's LEGAL lists to the files of
  # a ruby it reaches: Ruby's library holds Onigmo, Bison's skeleton,
  # dtoa, and the rest; each extension the code compiled into it; and the
  # files of the standard library that are wholly another's, theirs.
  def test_the_license_map_gives_rubys_files_the_licenses_of_the_code_its_legal_lists
    write("lib/ruby/4.1.0+5/x86_64-linux/enc/trans/japanese_euc.so", Binaries.elf(needed: %w[libc.so.6]))
    write("lib/ruby/4.1.0+5/x86_64-linux/digest/md5.so", Binaries.elf(needed: %w[libc.so.6]))
    write("lib/ruby/4.1.0+5/bundler/vendor/thor/lib/thor.rb", "class Thor; end\n")
    write("include/ruby-4.1.0+5/ruby/st.h", "/* st.h */\n")
    report = audit

    assert_empty report.violations.map(&:to_s)
    assert_empty %w[BSD-3-Clause Bison-exception-2.2 CC0-1.0 ISC LicenseRef-public-domain dtoa] - Outfit::LicensePolicy.ids(report.license_of("lib/libruby.so.4.1.0"))
    assert_equal %w[BSD-2-Clause GCC-exception-2.0-note GCC-exception-3.1 GPL-3.0-or-later LGPL-2.1-or-later LicenseRef-X0213-tables Ruby Unicode-3.0],
      Outfit::LicensePolicy.ids(report.license_of("lib/ruby/4.1.0+5/x86_64-linux/enc/trans/japanese_euc.so"))
    assert_equal "(Ruby OR BSD-2-Clause) AND Zlib AND #{TOOLCHAIN}", report.license_of("lib/ruby/4.1.0+5/x86_64-linux/digest/md5.so")
    assert_equal "MIT", report.license_of("lib/ruby/4.1.0+5/bundler/vendor/thor/lib/thor.rb")
    assert_equal "LicenseRef-public-domain", report.license_of("include/ruby-4.1.0+5/ruby/st.h")
  end

  # The code of Ruby's win32/win32.c and include/ruby/win32.h, as if this
  # Linux ruby held it, and the files of Ruby's source it comes from.
  CARRIED = WIN32.merge("paths" => ["win32/win32.c", "include/ruby/win32.h"], "platforms" => ["x86_64-linux"])
  CARRIED_SOURCE = { "win32/win32.c" => "/* The parts under the copyright above are marked \"Artistic or GPL\". */\n", "include/ruby/win32.h" => "/* win32.h */\n", "win32/file.c" => "/* file.c */\n" }.freeze

  # The SourceBundle of this Linux ruby, by a map whose ruby holds
  # +legal+, with pins whose Ruby source, in +folder+, holds +files+.
  def ruby_source_bundle(folder, legal, files = CARRIED_SOURCE)
    sources, downloads = RubySourceTarball.write(folder, files.merge("LEGAL" => LEGAL))
    LicenseAudit::SourceBundle.new(platform: "x86_64-linux", map: map_with_legal(legal), sources:, downloads:, origin: ORIGIN)
  end

  # A ruby that holds code of Ruby's source under a license that asks the
  # ruby to carry its source (Artistic-1.0-Perl, which licensing.md rules
  # so) carries those files of Ruby's source, as its tarball holds them,
  # and the release's bundle holds the same, whether it copies them from
  # the ruby or from the pins.
  def test_a_ruby_carries_the_files_of_rubys_source_whose_license_asks_it_to
    Dir.mktmpdir do |folder|
      bundle = ruby_source_bundle(folder, [ONIGMO, CARRIED])
      bundle.copy_into(@tree)
      copied = bundle.write(File.join(folder, "copied"), version: "0.0.0", ruby: @tree)
      pinned = bundle.write(File.join(folder, "pinned"), version: "0.0.0")
      tops = { copied => "copied", pinned => "pinned" }.map do |path, name|
        File.join(Outfit::Archive.unpack(path, into: File.join(folder, "unpacked-#{name}")), "ruby-x86_64_linux-sources")
      end

      assert_empty bundle.components
      assert_equal({ "ruby/include/ruby/win32.h" => "/* win32.h */\n", "ruby/win32/win32.c" => CARRIED_SOURCE.fetch("win32/win32.c") },
        files_in(File.join(@tree, "notices/sources")))
      tops.each { |top| assert_equal files_in(File.join(@tree, "notices/sources")), files_in(top).except("README.txt") }
      assert_includes File.read(File.join(tops.first, "README.txt")),
        "  ruby/  win32/win32.c, include/ruby/win32.h, of Ruby #{run_version} (GPL-1.0-or-later OR Artistic-1.0-Perl)"
    end
  end

  # The files under +folder+, by their paths there, with their text.
  def files_in(folder)
    Dir.glob("**/*", base: folder).select { |path| File.file?(File.join(folder, path)) }.sort.to_h { |path| [path, File.read(File.join(folder, path))] }
  end

  # The version of Ruby the real pins name.
  def run_version
    YAML.safe_load_file(LicenseAudit::SOURCES).dig("ruby", "version")
  end

  # The audit gives the files a ruby carries of Ruby's source to Ruby,
  # under the license of the code they hold, which a default ruby may
  # hold too; the SBOM lists them, and NOTICES.txt says where they are.
  def test_the_audit_accounts_for_the_files_of_rubys_source_a_ruby_carries
    Dir.mktmpdir { |folder| ruby_source_bundle(folder, [ONIGMO, CARRIED]).copy_into(@tree) }
    run = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, map: map_with_legal([ONIGMO, CARRIED]), outfit: "0.0.0", opt_in: true, readers: TestReaders.all)
    report = run.call
    sbom = LicenseAudit::Spdx.new(report, origin: ORIGIN, created: Time.utc(2026, 12, 13)).to_h
    text = LicenseAudit::Notices.new(report, origin: ORIGIN, map: run.map, version: "0.0.0", legal: LEGAL).text
    published = text[/^SOURCE THAT OUTFIT PUBLISHES.*?(?=^LICENSE TEXTS)/m].to_s

    assert_empty report.violations.map(&:to_s)
    assert_equal "ruby", report.owners.fetch("notices/sources/ruby/win32/win32.c").id
    assert_equal "GPL-1.0-or-later OR Artistic-1.0-Perl", report.license_of("notices/sources/ruby/include/ruby/win32.h")
    assert_includes sbom.fetch("files").map { |file| file.fetch("fileName") }, "./notices/sources/ruby/win32/win32.c"
    assert_includes published, "The code of Ruby's win32/win32.c, include/ruby/win32.h is licensed under\nGPL-1.0-or-later OR Artistic-1.0-Perl."
    assert_includes published, "in\n\n  notices/sources/ruby/\n"
    assert_includes published, "\n  #{ORIGIN.repository}/releases/download/TAG/ruby-0.0.0.x86_64_linux_optin.sources.tar.gz\n"
    assert Outfit::LicensePolicy.allowed?(CARRIED.fetch("license"), opt_in: false)
  end

  # The policy holds a ruby to its source: without it, the audit fails a
  # ruby that holds code under a license that asks the ruby to carry it,
  # a default ruby as much as an opt-in one.
  def test_a_ruby_that_holds_code_whose_license_asks_for_its_source_fails_without_it
    held = "ruby holds win32/win32.c, include/ruby/win32.h under GPL-1.0-or-later OR Artistic-1.0-Perl, which asks the ruby to carry its source here, and the ruby holds none"
    expected = ["policy: notices/sources/ruby/win32/win32.c: #{held}", "policy: notices/sources/ruby/include/ruby/win32.h: #{held}"]

    assert_equal expected, audit_with_legal([ONIGMO, CARRIED]).violations.map(&:to_s)
    Dir.mktmpdir { |folder| ruby_source_bundle(folder, [ONIGMO, CARRIED]).copy_into(@tree) }
    assert_empty audit_with_legal([ONIGMO, CARRIED]).violations.map(&:to_s)
  end

  # With the Ruby source the ruby is built from, each file the ruby
  # carries has to be Ruby's, byte for byte, and Ruby's source has to
  # hold a file at each path of the code.
  def test_the_source_a_ruby_carries_is_the_ruby_sources_byte_for_byte
    text = "= LEGAL\n\n[win32/win32.c]\n[include/ruby/win32.h]\n\n  You can apply the Artistic License to these files.\n"
    write("notices/sources/ruby/win32/win32.c", "/* win32.c, changed */\n")
    write("notices/sources/ruby/include/ruby/win32.h", "/* win32.h */\n")
    held = "ruby holds win32/win32.c, include/ruby/win32.h under GPL-1.0-or-later OR Artistic-1.0-Perl, which asks the ruby to carry"

    assert_equal ["policy: notices/sources/ruby/win32/win32.c: #{held} this file as Ruby's source holds it, and the ruby doesn't"],
      audit_with_source([CARRIED], text, CARRIED_SOURCE).violations.map(&:to_s)
    assert_equal ["policy: notices/sources/ruby/win32/win32.c: #{held} its source, and Ruby's source holds no file at win32/win32.c"],
      audit_with_source([CARRIED], text, CARRIED_SOURCE.except("win32/win32.c")).violations.map(&:to_s)
    write("notices/sources/ruby/win32/win32.c", CARRIED_SOURCE.fetch("win32/win32.c"))
    assert_empty audit_with_source([CARRIED], text, CARRIED_SOURCE).violations.map(&:to_s)
  end

  # A folder of Outfit's patches, laid out as outfit-rb/patches is, whose
  # series for x86_64-linux of Ruby's line is +patches+, by name with
  # its text, and of OpenSSL's line is empty.
  def patches_folder(folder, patches)
    lines = { "4.1" => patches, "openssl/#{OPENSSL[/\A\d+\.\d+/]}" => {} }
    lines.each do |line, texts|
      FileUtils.mkdir_p(File.join(folder, line))
      File.write(File.join(folder, line, "series.yml"), { "x86_64-linux" => texts.keys }.to_yaml)
      texts.each { |name, text| File.write(File.join(folder, line, "#{name}.patch"), text) }
    end
    folder
  end

  # Ruby's own copy of a file whose code is under a license that asks the
  # ruby to carry its source is the source only while Outfit's patches
  # leave it alone, which licensing.md asks of them, so the audit fails a
  # ruby whose build applied a patch that changes one.
  def test_a_patch_that_changes_a_file_whose_source_the_ruby_carries_fails_the_ruby
    diff = -> (path) { "Subject: A change\n---\n--- a/#{path}\n+++ b/#{path}\n@@ -1 +1 @@\n-old\n+new\n" }
    refusal = "policy: 4.1/win32-change.patch: changes win32/win32.c, which ruby holds under GPL-1.0-or-later OR Artistic-1.0-Perl, " \
      "and licensing.md forbids Outfit's patches to change it"
    Dir.mktmpdir { |folder| ruby_source_bundle(folder, [ONIGMO, CARRIED]).copy_into(@tree) }
    Dir.mktmpdir do |folder|
      run = lambda do |patches|
        LicenseAudit.new(platform: "x86_64-linux", tree: @tree, map: map_with_legal([ONIGMO, CARRIED]), outfit: "0.0.0", opt_in: true, readers: TestReaders.all,
          patches: patches_folder(File.join(folder, patches.keys.join), patches)).call.violations.map(&:to_s)
      end

      assert_equal [refusal], run.call({ "win32-change" => diff.call("win32/win32.c") })
      assert_empty run.call({ "file-change" => diff.call("win32/file.c") })
    end
  end

  # The map's gems with win32ole's, which Ruby's source bundles, as this
  # Linux ruby's: its specification gives Ruby's license, and its
  # win32ole.c keeps the terms of the Perl code it was ported from.
  WIN32OLE = {
    "license" => "(Ruby OR BSD-2-Clause) AND (GPL-1.0-or-later OR Artistic-1.0-Perl)",
    "platforms" => ["x86_64-linux"],
    "why" => "win32ole.c's terms.",
  }.freeze

  def map_with_gems(gems)
    map = YAML.safe_load_file(LicenseAudit::MAP)
    map["gems"] = map.fetch("gems").merge(gems)
    "#{@tree}-licenses.yml".tap { |path| File.write(path, YAML.dump(map)) }
  end

  # A bundled gem whose license asks the ruby to carry its source carries
  # the .gem that Ruby's source bundles it as, and fails the audit
  # without it; the gem's notices say where it is. Its win32ole.c names
  # the GNU General Public License across two lines, and the gem's license
  # accounts for it.
  def test_a_bundled_gem_whose_license_asks_for_its_source_carries_its_gem
    write_gem("win32ole", "1.9.3", %w[Ruby BSD-2-Clause])
    write("lib/ruby/gems/4.1.0+5/gems/win32ole-1.9.3/ext/win32ole/win32ole.c",
      " *  You may distribute under the terms of either the GNU General Public\n *  License or the Artistic License, as specified in the README file\n")
    map = map_with_gems("win32ole" => WIN32OLE)
    run = -> { LicenseAudit.new(platform: "x86_64-linux", tree: @tree, map:, outfit: "0.0.0", opt_in: true, readers: TestReaders.all) }
    held = "gem-win32ole-1.9.3 holds gems/win32ole-1.9.3.gem under #{WIN32OLE.fetch('license')}, which asks the ruby to carry its source here, and the ruby holds none"

    assert_equal ["policy: notices/sources/ruby/gems/win32ole-1.9.3.gem: #{held}"], run.call.call.violations.map(&:to_s)
    Dir.mktmpdir do |folder|
      sources, downloads = RubySourceTarball.write(folder, { "LEGAL" => LEGAL, "gems/win32ole-1.9.3.gem" => "pretend win32ole\n", "gems/win32ole-extra-1.0.gem" => "other\n" })
      LicenseAudit::SourceBundle.new(platform: "x86_64-linux", map:, sources:, downloads:, origin: ORIGIN).copy_into(@tree)
    end
    audit_run = run.call
    report = audit_run.call
    text = LicenseAudit::Notices.new(report, origin: ORIGIN, map: audit_run.map, version: "0.0.0", legal: LEGAL).text

    assert_empty report.violations.map(&:to_s)
    assert_equal({ "ruby/gems/win32ole-1.9.3.gem" => "pretend win32ole\n" }, files_in(File.join(@tree, "notices/sources")))
    assert_equal "gem-win32ole-1.9.3", report.owners.fetch("notices/sources/ruby/gems/win32ole-1.9.3.gem").id
    assert_includes text, "The code of Ruby's gems/win32ole-1.9.3.gem is licensed under\n#{WIN32OLE.fetch('license')}."
  end

  # A component under a license that asks the ruby to carry its source
  # needs its source pinned, unless a part of it carries its source.
  def test_a_component_whose_license_asks_the_ruby_to_carry_its_source_needs_a_pin
    perl = OFFER.merge("id" => "perl", "license" => "Artistic-1.0-Perl", "source" => nil, "files" => ["tools/perl"], "binaries" => [])
    write("tools/perl", "#!/usr/bin/perl\n")
    map = YAML.safe_load_file(LicenseAudit::MAP).tap { |each| each.fetch("components") << perl }
    File.write(path = "#{@tree}-licenses.yml", YAML.dump(map))
    report = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, map: path, outfit: "0.0.0", opt_in: true, readers: TestReaders.all).call

    assert_equal ["policy: tools/perl: perl is Artistic-1.0-Perl, which asks the ruby to carry its source, and needs a source pin in inputs/sources.yml"],
      report.violations.map(&:to_s)
  end

  # A file of Ruby's source whose path leads out of its folder is never
  # written outside the folder of the ruby's sources.
  def test_a_file_of_rubys_source_that_leads_out_of_its_folder_stops_the_bundle
    Dir.mktmpdir do |folder|
      bundle = ruby_source_bundle(folder, [CARRIED.merge("paths" => ["win32"])], { "win32/../../escaped.c" => "/* escaped */\n" })

      error = assert_raises(LicenseAudit::SourceBundle::Error) { bundle.copy_into(File.join(folder, "ruby")) }
      assert_equal "Ruby's source holds win32/../../escaped.c, which leads out of notices/sources/ruby/", error.message
      refute_path_exists File.join(folder, "ruby", "notices", "escaped.c")
    end
  end

  # Every path Ruby's LEGAL lists is one inputs/licenses.yml names, on
  # some platform or with why no ruby holds it, so that code a new Ruby
  # adds to LEGAL fails the audit until someone maps its license; and the
  # map names no path LEGAL doesn't list, which would be another Ruby's.
  def test_the_license_map_names_every_path_rubys_legal_lists_and_no_other
    text = "= LEGAL\n\n[regcomp.c]\n[win32/win32.c]\n\n  Terms.\n\n[benchmark/so_array.rb]\n\n  Unclear.\n\n[ext/new/new.c]\n\n  New terms.\n"

    expected = [
      "legal: LEGAL: Ruby's LEGAL lists ext/new/new.c, which no entry's legal in inputs/licenses.yml names, under terms no path it names comes with",
      "legal: LEGAL: an entry's legal in inputs/licenses.yml names regexec.c, which Ruby's LEGAL doesn't list",
    ]

    assert_equal expected, audit_with_legal([ONIGMO, WIN32, BENCHMARKS], text:).violations.map(&:to_s)
    assert_empty audit_with_legal([ONIGMO, WIN32, BENCHMARKS]).violations.map(&:to_s)
  end

  # The map can name a path LEGAL doesn't list by saying so.
  def test_a_part_that_says_legal_does_not_list_it_passes
    unlisted = { "paths" => ["prism/encoding.c"], "license" => "MIT", "compiled_into" => ["library"], "unlisted" => true }

    assert_empty audit_with_legal([ONIGMO, unlisted], text: "= LEGAL\n\n[regcomp.c]\n[regexec.c]\n\n  Terms.\n").violations.map(&:to_s)
  end

  # A path Ruby's LEGAL lists anew, with the terms a path the map names
  # comes with, has that path's license: under a license the policy
  # allows in both rubies, the audit passes, and lists the path for a
  # person to map; under one the policy allows only in the opt-in ruby,
  # the audit of the default ruby fails, where code compiled into Ruby
  # can't be left out, and the opt-in ruby's passes for a license that
  # asks only for a credit.
  def test_a_path_legal_lists_anew_with_terms_the_map_knows_has_their_license
    cc0 = { "paths" => ["ccan/str/str.h"], "license" => "CC0-1.0", "compiled_into" => ["library"] }
    credit = { "paths" => ["lib/rdoc/icons"], "license" => "CC-BY-2.5" }
    text = "= LEGAL\n\n[ccan/str/str.h]\n\n  Under the {CC0}[https://creativecommons.org/choose/zero/].\n\n" \
      "[ccan/new/new.h]\n\n  Under the {CC0 1.0}[https://creativecommons.org/choose/zero/].\n\n" \
      "[lib/rdoc/icons]\n[lib/new/icons]\n\n  Under the {CC-BY}[https://creativecommons.org/licenses/by/2.5/].\n"
    both = audit_with_legal([cc0, credit], opt_in: false, text: text.sub("[lib/new/icons]\n", ""))

    assert_empty both.violations.map(&:to_s).grep(/LEGAL/)
    assert_equal [LicenseAudit::LegalMap::Recognized.new(path: "ccan/new/new.h", license: "CC0-1.0", like: "ccan/str/str.h")], both.unmapped
    refused = "policy: LEGAL: Ruby's LEGAL lists lib/new/icons under the terms of lib/rdoc/icons, CC-BY-2.5, and inputs/licenses.yml's legal " \
      "doesn't name it, and the policy allows only in the opt-in ruby, and no build can leave out what no file of the ruby is a copy of: lib/new/icons"
    assert_equal [refused], audit_with_legal([cc0, credit], opt_in: false, text:).violations.map(&:to_s).grep(/LEGAL/)
    assert_equal %w[ccan/new/new.h lib/new/icons], audit_with_legal([cc0, credit], text:).unmapped.map(&:path)
    assert_equal ["legal: LEGAL: Ruby's LEGAL lists lib/new/icons, which no entry's legal in inputs/licenses.yml names, under terms no path it names comes with"],
      audit_with_legal([cc0, { "paths" => ["lib/rdoc/icons"], "why" => "Not in a ruby." }], text:).violations.map(&:to_s)
  end

  # A file of a ruby that is a copy of a file of a path Ruby's LEGAL
  # lists anew is wholly that path's code, under its license. Under a
  # license the policy allows only in the opt-in ruby, the default ruby
  # passes once its build has left the copies out, and the opt-in ruby
  # with them; a file of the path that no file of the ruby is a copy of
  # may be compiled into one, and fails the default ruby.
  def test_a_file_that_is_a_copy_of_a_path_legal_lists_anew_has_its_license
    credit = { "paths" => ["lib/rdoc/icons"], "license" => "CC-BY-2.5", "files" => ["{prefix}lib/ruby/{abi}/rdoc/icons/*"] }
    text = "= LEGAL\n\n[lib/rdoc/icons]\n[lib/new]\n\n  Under the {CC-BY}[https://creativecommons.org/licenses/by/2.5/].\n"
    icon = "\x89PNG an icon".b
    source = { "lib/new/icon.png" => icon, "lib/new/empty.rb" => "" }
    write("lib/ruby/4.1.0+5/new/icon.png", icon)
    opt_in = audit_with_source([credit], text, source)

    assert_empty opt_in.violations.map(&:to_s)
    assert_equal "CC-BY-2.5", opt_in.license_of("lib/ruby/4.1.0+5/new/icon.png")
    assert_equal ["policy: lib/ruby/4.1.0+5/new/icon.png: ruby holds lib/new under CC-BY-2.5, which the policy allows only in the opt-in ruby"],
      audit_with_source([credit], text, source, opt_in: false).violations.map(&:to_s).grep(/new/)

    FileUtils.rm(File.join(@tree, "lib/ruby/4.1.0+5/new/icon.png"))
    write(LicenseAudit::LEFT_OUT, "Left out:\n\nlib/new/icon.png\tlib/ruby/4.1.0+5/new/icon.png\n")
    assert_empty audit_with_source([credit], text, source, opt_in: false).violations.map(&:to_s).grep(/new/)
    compiled = "policy: LEGAL: Ruby's LEGAL lists lib/new under the terms of lib/rdoc/icons, CC-BY-2.5, and inputs/licenses.yml's legal doesn't name it, " \
      "and the policy allows only in the opt-in ruby, and no build can leave out what no file of the ruby is a copy of: lib/new/compiled.c"
    assert_equal [compiled], audit_with_source([credit], text, source.merge("lib/new/compiled.c" => "int x;\n"), opt_in: false).violations.map(&:to_s).grep(/new/)
  end

  # The map may name a path LEGAL no longer lists once Ruby's source no
  # longer holds it, as when Ruby moves code, and lists it for a person
  # to drop; while the source holds it, it could be under any terms.
  def test_the_map_names_a_path_legal_drops_only_once_rubys_source_drops_it
    text = "= LEGAL\n\n[regcomp.c]\n[win32/win32.c]\n\n  Terms.\n\n[benchmark/so_array.rb]\n\n  Unclear.\n"
    moved = audit_with_source([ONIGMO, WIN32, BENCHMARKS], text, { "regcomp.c" => "regcomp\n", "regexec/regexec.c" => "regexec\n" })

    assert_empty moved.violations.map(&:to_s)
    assert_equal [LicenseAudit::LegalMap::Dropped.new(path: "regexec.c")], moved.unmapped
    assert_equal "inputs/licenses.yml's legal names regexec.c, which Ruby's LEGAL no longer lists and Ruby's source no longer holds", moved.unmapped.first.to_s
    assert_equal ["legal: LEGAL: an entry's legal in inputs/licenses.yml names regexec.c, which Ruby's LEGAL doesn't list, and Ruby's source holds"],
      audit_with_source([ONIGMO, WIN32, BENCHMARKS], text, { "regexec.c" => "regexec\n" }).violations.map(&:to_s)
  end

  # A LEGAL in a form the audit can't read fails the audit whole, rather
  # than each path it no longer finds.
  def test_a_legal_the_audit_cant_read_fails_the_audit
    text = "= LEGAL NOTICE INFORMATION\n\nregcomp.c:\n\n  Terms.\n"

    assert_equal ["legal: LEGAL: the audit can't read Ruby's LEGAL: it lists no path in brackets"],
      audit_with_legal([ONIGMO, WIN32, BENCHMARKS], text:).violations.map(&:to_s)
  end

  # NOTICES.txt carries the text of every license and exception the SBOM
  # names, from the file inputs/licenses.yml's texts gives it; a license
  # with none keeps the ruby from shipping.
  def test_notices_carry_the_text_of_every_license_the_ruby_holds
    audit_run = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, outfit: "0.0.0", opt_in: true, readers: TestReaders.all)
    report = audit_run.call
    notices = LicenseAudit::Notices.new(report, origin: ORIGIN, map: audit_run.map, version: audit_run.ruby_version, legal: LEGAL)
    gpl = File.read(File.join(LicenseAudit::Notices::NOTICES, "licenses", "GPL-3.0-or-later.txt"))

    assert_includes notices.text, "=== licenses/GPL-3.0-or-later.txt\n\n#{gpl.strip}\n"
    assert_includes notices.text, "=== licenses/LicenseRef-public-domain.txt\n"
    assert_empty notices.missing_texts
    assert_includes notices.text, "License text: gcc/, below"

    map = audit_run.map.merge("texts" => audit_run.map.fetch("texts").except("GCC-exception-3.1"))
    unmapped = LicenseAudit::Notices.new(report, origin: ORIGIN, map:, version: audit_run.ruby_version, legal: LEGAL)
    assert_includes LicenseAudit.problems(report, unmapped), "missing-text: GCC-exception-3.1 has no text in inputs/licenses.yml's texts"
    gone = audit_run.map.merge("texts" => audit_run.map.fetch("texts").merge("GCC-exception-3.1" => "licenses/gone.txt"))
    assert_equal ["GCC-exception-3.1"], LicenseAudit::Notices.new(report, origin: ORIGIN, map: gone, version: audit_run.ruby_version, legal: LEGAL).missing_texts
  end

  # A license SPDX's list doesn't name is a LicenseRef, whose full text
  # the SBOM carries (SPDX 2.3, section 10).
  def test_the_sbom_carries_the_text_of_each_license_spdx_does_not_list
    sbom = LicenseAudit::Spdx.new(audit, origin: ORIGIN, created: Time.utc(2026, 12, 12)).to_h
    extracted = sbom.fetch("hasExtractedLicensingInfos").to_h { |info| [info.fetch("licenseId"), info.fetch("extractedText")] }

    assert_equal File.read(File.join(LicenseAudit::Notices::NOTICES, "licenses", "LicenseRef-public-domain.txt")), extracted.fetch("LicenseRef-public-domain")
    assert_includes sbom.fetch("files").map { |file| file.fetch("licenseConcluded") }.join(" "), "LicenseRef-public-domain"
  end

  # Code that Ruby's LEGAL lists is judged by the policy as any
  # component is.
  def test_the_policy_judges_the_code_rubys_legal_lists
    gpl = ONIGMO.merge("license" => "GPL-3.0-only")
    mpl = DID_YOU_MEAN.merge("license" => "MPL-2.0")
    write("lib/ruby/4.1.0+5/did_you_mean.rb", "module DidYouMean; end\n")

    assert_equal ["policy: lib/libruby.so.4.1.0: ruby holds regcomp.c, regexec.c under GPL-3.0-only, which the policy does not allow in an app"],
      audit_with_legal([gpl]).violations.map(&:to_s)
    assert_equal ["policy: lib/ruby/4.1.0+5/did_you_mean.rb: ruby holds lib/did_you_mean under MPL-2.0, which the policy allows only in the opt-in ruby"],
      audit_with_legal([mpl], opt_in: false).violations.map(&:to_s).grep(/did_you_mean/)
  end

  # SPDX requires each SPDXID once in a document, and the ruby's package
  # is a package beside its components', one of which is Ruby itself.
  def test_every_element_of_the_sbom_has_an_spdxid_of_its_own
    sbom = LicenseAudit::Spdx.new(audit, origin: ORIGIN, created: Time.utc(2026, 10, 26)).to_h
    ids = [sbom, *sbom.fetch("packages"), *sbom.fetch("files")].map { |element| element.fetch("SPDXID") }

    assert_includes sbom.fetch("packages").map { |package| package.fetch("SPDXID") }, LicenseAudit::Spdx::RUBY_ID
    assert_equal ids.uniq, ids
  end

  # The notices list the ruby and its components, and nothing of the gems
  # installed into it later or of a program that carries it, whose
  # licenses are for others to give. So the heading names the ruby, and
  # the opening says what is not listed.
  def test_notices_say_they_list_the_ruby_and_not_what_is_added_to_it
    audit_run = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, outfit: "0.0.0", opt_in: true, readers: TestReaders.all)
    text = LicenseAudit::Notices.new(audit_run.call, origin: ORIGIN, map: audit_run.map, version: audit_run.ruby_version, legal: LEGAL).text

    assert_equal "The ruby in this folder", text.lines.first.chomp
    assert_includes text.split("COMPONENTS").first.tr("\n", " "),
      "The gems installed into this ruby later, and any program that carries it, are not listed here"
  end

  # Ruby's LEGAL is the one in the Ruby source the ruby is built from,
  # which the notices are given, under Ruby's folder of license texts; a
  # copy that folder holds, which may be another Ruby's, never ships.
  def test_notices_give_rubys_legal_from_the_source_in_place_of_a_copy_among_the_notices
    audit_run = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, outfit: "0.0.0", opt_in: true, readers: TestReaders.all)
    report = audit_run.call
    Dir.mktmpdir do |notices|
      FileUtils.mkdir_p(File.join(notices, "ruby"))
      File.write(File.join(notices, "ruby", "COPYING"), "Ruby's license\n")
      File.write(File.join(notices, "ruby", "LEGAL"), "another Ruby's LEGAL\n")
      text = LicenseAudit::Notices.new(report, origin: ORIGIN, map: audit_run.map, version: audit_run.ruby_version, legal: LEGAL, notices:).text

      assert_includes text, "=== ruby/COPYING\n\nRuby's license\n"
      assert_includes text, "=== ruby/LEGAL\n\n#{LEGAL.strip}\n"
      assert_equal 1, text.scan("=== ruby/LEGAL").size
      refute_includes text, "another Ruby's LEGAL"
    end
    shipped = LicenseAudit::Notices.new(report, origin: ORIGIN, map: audit_run.map, version: audit_run.ruby_version, legal: LEGAL).text
    assert_includes shipped, "=== ruby/LEGAL\n\n#{LEGAL.strip}\n"
    assert_equal 1, shipped.scan("=== ruby/LEGAL").size
  end

  def test_notices_tell_the_recipient_how_to_replace_the_lgpl_library_and_where_its_source_is
    audit_run = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, outfit: "0.0.0", opt_in: true, readers: TestReaders.all)
    notices = LicenseAudit::Notices.new(audit_run.call, origin: ORIGIN, map: audit_run.map, version: audit_run.ruby_version, legal: LEGAL)
    text = notices.text

    assert_includes text, "LIBRARIES UNDER THE GNU LESSER GENERAL PUBLIC LICENSE"
    assert_includes text, "  lib/libcrypt.so.2"
    assert_includes text, "#{ORIGIN.repository}/releases/download/TAG/ruby-#{audit_run.ruby_version}.x86_64_linux_optin.sources.tar.gz"
    assert_includes text, "=== libxcrypt/COPYING.LIB"
    refute_includes text, "AGPL"
    assert_includes text, "License text: lib/ruby/gems/4.1.0+5/gems/csv-3.3.5/LICENSE.txt"
    assert_empty notices.missing
  end

  # A ruby names no version of Outfit's, so a release's source bundle is
  # named with VERSION, and the notices say how to read it only where one
  # is named: a phone's ruby ships nothing whose source a license asks
  # for.
  def test_only_notices_that_name_a_source_bundle_say_how_to_read_its_version
    audit_run = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, outfit: "5d14416a", opt_in: true, readers: TestReaders.all)
    linux = LicenseAudit::Notices.new(audit_run.call, origin: ORIGIN, map: audit_run.map, version: audit_run.ruby_version, legal: LEGAL).text
    Dir.mktmpdir do |tree|
      FileUtils.mkdir_p(File.join(tree, "lib/ruby/4.1.0+5"))
      File.write(File.join(tree, "lib/ruby/4.1.0+5/set.rb"), "class Set; end\n")
      phone = LicenseAudit.new(platform: "android", tree:, outfit: "5d14416a", readers: TestReaders.all)
      android = LicenseAudit::Notices.new(phone.call, origin: ORIGIN, map: phone.map, version: phone.ruby_version, legal: LEGAL).text

      assert_includes linux, "Where an address below says TAG, read it as the tag of an Outfit\nrelease that publishes this ruby."
      refute_includes android, "TAG"
    end
  end

  def test_the_commit_that_builds_is_the_one_given_or_else_the_checkouts
    assert_equal "5d14416a", LicenseAudit.origin(env: { "OUTFIT_COMMIT" => "5d14416a" }).commit
    assert_match(/\A\h{40}\z/, LicenseAudit.origin(env: {}).commit)
    Dir.mktmpdir do |directory|
      error = assert_raises(RuntimeError) { LicenseAudit.origin(env: {}, root: File.join(directory, "absent")) }
      assert_includes error.message, "OUTFIT_COMMIT is not set"
    end
  end

  # A caller's run of rubies.yml builds from the pins of the caller's
  # commit, so the origin is the caller's repository at that commit; the
  # two come together, since a repository with this checkout's commit
  # would lead nowhere.
  def test_the_origin_names_the_repository_given_with_its_commit_or_else_outfits
    given = LicenseAudit.origin(env: { "OUTFIT_REPOSITORY" => "https://github.com/outfit-rb/builds", "OUTFIT_COMMIT" => "45fde2e" })

    assert_equal LicenseAudit::Origin.new(repository: "https://github.com/outfit-rb/builds", commit: "45fde2e"), given
    assert_equal "https://github.com/outfit-rb/builds/tree/45fde2e", given.url
    assert_equal LicenseAudit::Origin::OUTFIT, LicenseAudit.origin(env: { "OUTFIT_COMMIT" => "5d14416a" }).repository
    error = assert_raises(RuntimeError) { LicenseAudit.origin(env: { "OUTFIT_REPOSITORY" => "https://github.com/outfit-rb/builds" }) }
    assert_includes error.message, "OUTFIT_REPOSITORY is set without OUTFIT_COMMIT"
  end

  # The NOTICES.txt and SBOM of every ruby of a build hold the one commit
  # it is built at, with the repository whose files at that commit hold
  # the pins of what it is built from.
  def test_the_notices_and_the_sbom_name_the_commit_the_ruby_is_built_at
    origin = LicenseAudit::Origin.new(repository: "https://github.com/outfit-rb/builds", commit: "45fde2e")
    audit_run = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, outfit: origin.commit, opt_in: true, readers: TestReaders.all)
    report = audit_run.call
    text = LicenseAudit::Notices.new(report, origin:, map: audit_run.map, version: audit_run.ruby_version, legal: LEGAL).text
    sbom = LicenseAudit::Spdx.new(report, origin:, created: Time.utc(2026, 12, 12)).to_h

    assert_includes text.split("COMPONENTS").first, "Outfit (https://github.com/outfit-rb/build-tools)"
    assert_includes text.split("COMPONENTS").first, "\n  https://github.com/outfit-rb/builds/tree/45fde2e\n"
    ruby = sbom.fetch("packages").find { |package| package.fetch("SPDXID") == LicenseAudit::Spdx::RUBY_ID }
    assert_equal "45fde2e", ruby.fetch("versionInfo")
    assert_equal "built at https://github.com/outfit-rb/builds/tree/45fde2e", ruby.fetch("sourceInfo")
  end

  # A ruby of outfit-rb/builds-dev is published by that repository's
  # releases, so its notices and SBOM send a reader there, and a local
  # build, with no repository given, to Outfit's own.
  def test_the_releases_the_notices_and_the_sbom_name_are_those_of_the_repository_that_builds
    origin = LicenseAudit::Origin.new(repository: "https://github.com/outfit-rb/builds-dev", commit: "45fde2e")
    audit_run = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, outfit: origin.commit, opt_in: true, readers: TestReaders.all)
    report = audit_run.call
    text = LicenseAudit::Notices.new(report, origin:, map: audit_run.map, version: audit_run.ruby_version, legal: LEGAL).text
    sbom = LicenseAudit::Spdx.new(report, origin:, created: Time.utc(2026, 12, 12)).to_h
    ruby = sbom.fetch("packages").find { |package| package.fetch("SPDXID") == LicenseAudit::Spdx::RUBY_ID }

    assert_equal "https://github.com/outfit-rb/builds-dev/releases", origin.releases
    assert_equal "https://github.com/outfit-rb/builds-dev/releases", ruby.fetch("downloadLocation")
    assert_match %r{\Ahttps://github.com/outfit-rb/builds-dev/spdx/#{Regexp.escape(ruby.fetch('name'))}-45fde2e-\h{16}\z}, sbom.fetch("documentNamespace")
    assert_includes text, "https://github.com/outfit-rb/builds-dev/releases/download/TAG/ruby-#{audit_run.ruby_version}.x86_64_linux_optin.sources.tar.gz"
    refute_includes text, "outfit-rb/builds/"
    assert_equal "#{LicenseAudit::Origin::OUTFIT}/releases", LicenseAudit.origin(env: { "OUTFIT_COMMIT" => "5d14416a" }).releases
  end

  # Each Linux ruby's bundle holds libxcrypt's source, with its
  # license and how it was built.
  # Puts +content+ in the download cache +downloads+ as the file +name+,
  # where DownloadCache keeps it, under its SHA-256.
  def in_download_cache(downloads, name, content)
    folder = File.join(downloads, Digest::SHA256.hexdigest(content))
    FileUtils.mkdir_p(folder)
    File.binwrite(File.join(folder, name), content)
  end

  # A sources.yml in +directory+ that pins libxcrypt to a small file
  # already in its download cache, and the
  # SourceBundle for x86_64-linux that reads it.
  # The source bundle of glibc Linux's opt-in ruby, which holds
  # libxcrypt, is named for that ruby; its default ruby has none.
  def test_an_opt_in_rubys_source_bundle_is_named_for_it
    Dir.mktmpdir do |directory|
      path = linux_bundle(directory).write(directory, version: "0.0.0")

      assert_equal "ruby-0.0.0.x86_64_linux_optin.sources.tar.gz", File.basename(path)
      unpacked = Outfit::Archive.unpack(path, into: File.join(directory, "unpacked"))
      assert_equal ["ruby-x86_64_linux_optin-sources"], Dir.children(unpacked)
      readme = File.read(File.join(unpacked, "ruby-x86_64_linux_optin-sources", "README.txt"))
      assert_includes readme, "Outfit's\nx86_64-linux opt-in ruby ships"
    end
  end

  # The command writes the bundle from the pins and the download cache it
  # is given, as it audits from them, and names it for the version it is
  # given.
  def test_the_command_writes_the_source_bundle_from_its_pins_and_downloads
    Dir.mktmpdir do |directory|
      linux_bundle(directory)
      out = StringIO.new
      arguments = ["--platform", "x86_64-linux", "--opt-in", "--sources", File.join(directory, "bundles"), "--version", "0.0.0"]

      assert_equal 0, LicenseAudit::CLI.new(arguments, out:, pins: File.join(directory, "sources.yml"), downloads: File.join(directory, "downloads")).call
      path = File.join(directory, "bundles", "ruby-0.0.0.x86_64_linux_optin.sources.tar.gz")
      assert_equal "Wrote #{path}\n", out.string
      unpacked = Outfit::Archive.unpack(path, into: File.join(directory, "unpacked"))
      assert_equal "pretend libxcrypt-#{LIBXCRYPT}.tar.xz", File.read(File.join(unpacked, "ruby-x86_64_linux_optin-sources", "libxcrypt", "libxcrypt-#{LIBXCRYPT}.tar.xz"))
    end
  end

  # Without --version, the bundle is named for the Ruby the pins name, as
  # the notices are.
  def test_the_command_names_the_source_bundle_for_the_ruby_the_pins_name_when_given_no_version
    Dir.mktmpdir do |directory|
      linux_bundle(directory)
      pins = File.join(directory, "sources.yml")
      File.write(pins, YAML.safe_load_file(pins).merge("ruby" => { "version" => "4.0.0-test" }).to_yaml)
      arguments = ["--platform", "x86_64-linux", "--opt-in", "--sources", File.join(directory, "bundles")]

      assert_equal 0, LicenseAudit::CLI.new(arguments, out: StringIO.new, pins:, downloads: File.join(directory, "downloads")).call
      assert_equal ["ruby-4.0.0-test.x86_64_linux_optin.sources.tar.gz"], Dir.children(File.join(directory, "bundles"))
    end
  end

  # GMP's source comes from a mirror of its pin when its URL can't serve
  # it, so that one server's outage stops no build.
  def test_the_source_bundle_takes_a_pins_source_from_a_mirror_when_its_url_cannot_serve_it
    server = LoopbackServer.new({ "/mirror/gmp-#{GMP}.tar.xz" => [200, {}, "pretend gmp-#{GMP}.tar.xz"] })
    Dir.mktmpdir do |directory|
      bundle = linux_bundle(directory, gmp: { "url" => server.url("/gone/gmp-#{GMP}.tar.xz"), "mirrors" => [server.url("/mirror/gmp-#{GMP}.tar.xz")] })
      capture_io { bundle.copy_into(@tree) }

      assert_equal "pretend gmp-#{GMP}.tar.xz", File.read(File.join(@tree, "notices/sources/gmp/gmp-#{GMP}.tar.xz"))
    end
  ensure
    server.stop
  end

  def linux_bundle(directory, gmp: {})
    downloads = File.join(directory, "downloads")
    pin = lambda do |name|
      in_download_cache(downloads, name, "pretend #{name}")
      { "url" => "https://example.com/#{name}", "sha256" => Digest::SHA256.hexdigest("pretend #{name}") }
    end
    sources = File.join(directory, "sources.yml")
    gmp_pin = gmp.empty? ? pin.call("gmp-#{GMP}.tar.xz") : { "sha256" => Digest::SHA256.hexdigest("pretend gmp-#{GMP}.tar.xz"), **gmp }
    File.write(sources, {
      "libxcrypt" => { "version" => LIBXCRYPT, **pin.call("libxcrypt-#{LIBXCRYPT}.tar.xz") },
      "gmp" => { "version" => GMP, **gmp_pin },
    }.to_yaml)
    LicenseAudit::SourceBundle.new(platform: "x86_64-linux", sources:, downloads:, opt_in: true, origin: ORIGIN)
  end

  # The app carries the source of each component whose license asks for
  # it, in notices/sources/, which it copies from the ruby, so the
  # source offer does not depend on any host. The audit
  # accounts for every file there as that component's source, the SBOM
  # lists them, and NOTICES.txt says where they are.
  def test_the_runtime_carries_the_sources_in_its_notices_and_the_audit_accounts_for_them
    Dir.mktmpdir do |directory|
      assert_equal File.join(@tree, "notices/sources"), linux_bundle(directory).copy_into(@tree)
    end
    run = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, outfit: "0.0.0", opt_in: true, readers: TestReaders.all)
    report = run.call
    owners = report.owners.transform_values(&:id)

    assert_empty report.violations.map(&:to_s)
    assert_equal "libxcrypt-source", owners.fetch("notices/sources/libxcrypt/libxcrypt-#{LIBXCRYPT}.tar.xz")
    assert_equal "libxcrypt-source", owners.fetch("notices/sources/libxcrypt/BUILD.txt")
    sbom = LicenseAudit::Spdx.new(report, origin: ORIGIN, created: Time.utc(2026, 11, 4)).to_h
    assert_includes sbom.fetch("files").map { |file| file.fetch("fileName") }, "./notices/sources/libxcrypt/libxcrypt-#{LIBXCRYPT}.tar.xz"
    text = LicenseAudit::Notices.new(report, origin: ORIGIN, map: run.map, version: run.ruby_version, legal: LEGAL).text
    lgpl = text[/^LIBRARIES UNDER THE GNU LESSER.*?(?=^LICENSE TEXTS)/m].to_s
    assert_includes lgpl, "in this ruby, in\n\n  notices/sources/libxcrypt/\n"
    assert_includes lgpl, "\n  #{ORIGIN.repository}/releases/download/TAG/ruby-#{run.ruby_version}.x86_64_linux_optin.sources.tar.gz\n"
    refute_includes lgpl, "  notices/sources/libxcrypt/BUILD.txt"
  end

  DESCRIPTION = "ruby 4.1.0preview1 (2026-10-11 master 2d08b5f42f)\n"

  # RUBY_DESCRIPTION holds Ruby's words, copied out of libruby, so it is
  # Ruby's file.
  def test_the_rubys_description_is_rubys
    write("RUBY_DESCRIPTION", DESCRIPTION)
    audit_run = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, outfit: "0.0.0", opt_in: true, readers: TestReaders.all)
    report = audit_run.call

    assert_empty report.violations.map(&:to_s)
    assert_equal "ruby", report.owners.fetch("RUBY_DESCRIPTION").id
  end

  # Every platform's ruby holds the file, and on each it is Ruby's.
  def test_every_platforms_ruby_owns_its_description
    Dir.mktmpdir do |tree|
      File.write(File.join(tree, "RUBY_DESCRIPTION"), DESCRIPTION)
      [*Outfit::Platform.names, *RubyBuilder::Mobile::PLATFORMS.keys].each do |platform|
        report = LicenseAudit.new(platform:, tree:, outfit: "0.0.0", readers: TestReaders.all).call

        assert_equal ["ruby", false], report.owners.fetch("RUBY_DESCRIPTION").then { |owner| [owner.id, owner.first_party] }, platform
      end
    end
  end

  # Ruby's build makes its Big5 transcoder from three of IBM's mapping
  # tables, which Unicode publishes in ICU's data repository under its
  # LICENSE, Unicode's and ICU's terms together; Ruby's LEGAL lists them
  # with no grant. So the notices of every ruby that holds the transcoder
  # list them, under both, in either ruby, with that LICENSE among the
  # license texts.
  def test_every_ruby_lists_the_big5_tables_its_transcoder_is_built_from_with_their_license
    write("#{ARCH}/enc/trans/big5.so", Binaries.elf(needed: %w[libc.so.6], payload: "Big5\0CP950\0CP951\0"))
    audit_run = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, outfit: "0.0.0", opt_in: true, readers: TestReaders.all)
    report = audit_run.call
    notices = LicenseAudit::Notices.new(report, origin: ORIGIN, map: audit_run.map, version: audit_run.ruby_version, legal: LEGAL)
    tables = report.present.find { |component| component.id == "big5-tables" }
    entries = audit_run.map.fetch("components").to_h { |entry| [entry.fetch("id"), entry] }

    assert_empty report.violations.map(&:to_s)
    assert_empty notices.missing
    assert_equal ["Unicode-3.0 AND ICU", ["#{ARCH}/enc/trans/big5.so"]], [tables.license, report.embedded_in(tables)]
    assert Outfit::LicensePolicy.allowed?(tables.license, opt_in: false)
    assert_equal entries.fetch("ruby").fetch("platforms"), entries.fetch("big5-tables").fetch("platforms")
    assert_includes notices.text, "License text: icu-data/, below"
    assert_includes notices.text, "=== icu-data/LICENSE\n\nUNICODE LICENSE V3\n"
    assert_includes notices.text, "1. ICU License - ICU 1.8.1 to ICU 57.1\n"
  end

  # The notices folder is audited too, but for the two files the audit
  # itself writes there: anything else in it belongs to a component.
  def test_a_file_in_the_notices_folder_that_no_component_owns_fails
    write("notices/NOTICES.txt", "The ruby in this folder\n")
    write("notices/sbom.spdx.json", "{}\n")
    write("notices/sources/stray.txt", "hello\n")
    write("notices/extra.txt", "hello\n")
    found = rules(audit)

    assert_includes found, ["unaccounted", "notices/sources/stray.txt"]
    assert_includes found, ["unaccounted", "notices/extra.txt"]
    refute_includes found, ["unaccounted", "notices/NOTICES.txt"]
    refute_includes found, ["unaccounted", "notices/sbom.spdx.json"]
  end

  def test_the_source_bundle_holds_the_pinned_sources_their_licenses_and_how_they_were_built
    Dir.mktmpdir do |directory|
      bundle = linux_bundle(directory)
      path = bundle.write(directory, version: "0.0.0")
      top = File.join(Outfit::Archive.unpack(path, into: File.join(directory, "unpacked")), "ruby-x86_64_linux_optin-sources")
      runtime = File.join(directory, "runtime")
      bundle.copy_into(runtime)
      assert_equal Dir.glob("**/*", base: top).sort - ["README.txt"], Dir.glob("**/*", base: File.join(runtime, "notices/sources")).sort

      assert_equal "pretend libxcrypt-#{LIBXCRYPT}.tar.xz", File.read(File.join(top, "libxcrypt/libxcrypt-#{LIBXCRYPT}.tar.xz"))
      assert_includes File.read(File.join(top, "libxcrypt/BUILD.txt")), "--enable-shared --disable-static --disable-obsolete-api"
      assert_path_exists File.join(top, "libxcrypt/COPYING.LIB")
      readme = File.read(File.join(top, "README.txt"))
      assert_includes readme, "  libxcrypt/"
      assert_includes readme, "Built at: #{ORIGIN.url}"
      assert_includes File.read(File.join(top, "libxcrypt/BUILD.txt")), "in the build at\n#{ORIGIN.url},"
      assert_equal "pretend gmp-#{GMP}.tar.xz", File.read(File.join(top, "gmp/gmp-#{GMP}.tar.xz"))
      gmp = File.read(File.join(top, "gmp/BUILD.txt"))
      assert_includes gmp, "lib/libgmp.so.10 in Outfit's x86_64-linux opt-in ruby is GMP #{GMP}"
      assert_includes gmp, "./configure --prefix=PREFIX --build=x86_64-pc-linux-gnu --host=x86_64-pc-linux-gnu --enable-shared --disable-static --enable-fat " \
        "CC=\"gcc -std=gnu17\"\n"
      assert_includes gmp, "copy\nPREFIX/lib/libgmp.so.10 over the ruby's lib/libgmp.so.10"
      assert_path_exists File.join(top, "gmp/COPYING.LESSERv3")
      assert_includes readme, "  gmp/  GMP, the GNU Multiple Precision Arithmetic Library, which backs Integer arithmetic on large numbers #{GMP} " \
        "(LGPL-3.0-or-later OR GPL-2.0-or-later)"
    end
  end

  # glibc's start code, as aarch64-linux's opt-in ruby's map entry has
  # it, linked into bin/ruby.
  GLIBC_START = {
    "id" => "glibc-start",
    "name" => "glibc's start code",
    "version" => "2.28-1",
    "license" => "LGPL-2.1-or-later",
    "kind" => "program",
    "download" => "https://example.com/glibc-2.28-1.src.rpm",
    "notice" => "glibc",
    "source" => "glibc",
    "ships" => "compiled into bin/ruby",
    "platforms" => ["aarch64-linux"],
    "opt_in" => true,
    "embedded" => [{ "files" => ["bin/ruby"] }],
  }.freeze

  # The files a SourceBundle of +platform+ reads for +entry+, glibc's
  # start code linked into bin/ruby: its map, its pins, its download
  # cache, and the object code of bin/ruby to relink it from.
  def glibc_sources(directory, entry)
    downloads = File.join(directory, "downloads")
    in_download_cache(downloads, "glibc-2.28-1.src.rpm", "pretend glibc")
    source = { "url" => "https://example.com/glibc-2.28-1.src.rpm", "sha256" => Digest::SHA256.hexdigest("pretend glibc") }
    File.write(sources = File.join(directory, "sources.yml"), { "glibc" => { "version" => "2.28-1", "image" => "manylinux", "source" => source } }.to_yaml)
    File.write(map = File.join(directory, "map.yml"), { "components" => [entry] }.to_yaml)
    File.write(object = File.join(directory, "main.o"), "object code")
    relink = {
      "bin/ruby" => LicenseAudit::SourceBundle::Relink.new(objects: [object], flags: %w[-pie -static-libgcc],
        libraries: %w[-Llib -lruby -Wl,--disable-new-dtags,-rpath,$ORIGIN/../lib]),
    }
    [map, sources, downloads, relink]
  end

  # A ruby that holds LGPL code linked into bin/ruby carries, beside that
  # code's source, the rest of bin/ruby's object code and how to link
  # bin/ruby again from it; the bundle a release publishes holds the
  # ruby's own folder, whose object code no pin gives.
  def test_the_source_bundle_carries_the_object_code_of_a_program_lgpl_code_is_linked_into
    Dir.mktmpdir do |directory|
      map, sources, downloads, relink = glibc_sources(directory, GLIBC_START)
      bundle = LicenseAudit::SourceBundle.new(platform: "aarch64-linux", map:, sources:, downloads:, opt_in: true, origin: ORIGIN)
      ruby = File.join(directory, "ruby")
      bundle.copy_into(ruby, relink:)
      folder = File.join(ruby, "notices/sources/glibc")
      path = bundle.write(directory, version: "0.0.0", ruby:)
      top = File.join(Outfit::Archive.unpack(path, into: File.join(directory, "unpacked")), "ruby-arm64_linux_optin-sources")

      assert_equal "object code", File.read(File.join(folder, "relink/bin/ruby/main.o"))
      assert_equal "pretend glibc", File.read(File.join(folder, "glibc-2.28-1.src.rpm"))
      assert_path_exists File.join(folder, "COPYING.LIB")
      assert_includes File.read(File.join(folder, "BUILD.txt")), "bin/ruby in Outfit's aarch64-linux opt-in ruby holds glibc's start code,\nsysdeps/aarch64/start.S of glibc 2.28"
      assert_includes File.read(File.join(folder, "BUILD.txt")),
        "gcc -pie -static-libgcc notices/sources/glibc/relink/bin/ruby/main.o -Llib -lruby -Wl,--disable-new-dtags,-rpath,\\$ORIGIN/../lib -o bin/ruby"
      assert_equal Dir.glob("**/*", base: File.join(ruby, "notices/sources")).sort, Dir.glob("**/*", base: top).sort - ["README.txt"]
      assert_raises(LicenseAudit::SourceBundle::Error) { bundle.write(File.join(directory, "elsewhere"), version: "0.0.0") }
    end
  end

  # A default ruby's bundle says it is the default ruby's.
  def test_a_default_rubys_source_bundle_names_the_default_ruby
    Dir.mktmpdir do |directory|
      map, sources, downloads, relink = glibc_sources(directory, GLIBC_START.except("opt_in"))
      bundle = LicenseAudit::SourceBundle.new(platform: "aarch64-linux", map:, sources:, downloads:, origin: ORIGIN)
      ruby = File.join(directory, "ruby")
      bundle.copy_into(ruby, relink:)
      path = bundle.write(directory, version: "0.0.0", ruby:)
      top = File.join(Outfit::Archive.unpack(path, into: File.join(directory, "unpacked")), "ruby-arm64_linux-sources")

      assert_equal "ruby-0.0.0.arm64_linux.sources.tar.gz", File.basename(path)
      assert_includes File.read(File.join(ruby, "notices/sources/glibc/BUILD.txt")), "bin/ruby in Outfit's aarch64-linux ruby holds glibc's start code,\nsysdeps/aarch64/start.S"
      assert_includes File.read(File.join(top, "README.txt")), "Outfit's\naarch64-linux ruby ships under a license"
    end
  end

  # A platform without LGPL code has no bundle, and its ruby has no
  # sources folder.
  def test_a_platform_that_ships_no_lgpl_library_has_no_source_bundle
    Dir.mktmpdir do |directory|
      bundle = LicenseAudit::SourceBundle.new(platform: "x86_64-linux", downloads: File.join(directory, "downloads"), origin: ORIGIN)

      assert_empty bundle.components
      assert_nil bundle.copy_into(File.join(directory, "ruby"))
      assert_nil bundle.write(File.join(directory, "bundles"), version: "0.0.0")
      assert_empty Dir.children(directory)
    end
  end

  # The bundle says how each component's source was built into the ruby,
  # and only the build's recipes say that.
  def test_a_component_with_source_the_bundle_has_no_build_instructions_for_stops_it
    Dir.mktmpdir do |directory|
      downloads = File.join(directory, "downloads")
      in_download_cache(downloads, "offer.tar.gz", "pretend offer")
      pin = { "version" => "3.0", "url" => "https://example.com/offer.tar.gz", "sha256" => Digest::SHA256.hexdigest("pretend offer") }
      File.write(sources = File.join(directory, "sources.yml"), { "offer" => pin }.to_yaml)
      File.write(map = File.join(directory, "map.yml"), { "components" => [OFFER.merge("notice" => "zlib")] }.to_yaml)
      bundle = LicenseAudit::SourceBundle.new(platform: "x86_64-linux", map:, sources:, downloads:, opt_in: true, origin: ORIGIN)

      error = assert_raises(RuntimeError) { bundle.copy_into(File.join(directory, "ruby")) }
      assert_equal "no build instructions for offer", error.message
    end
  end

  def test_the_command_fails_on_a_violation_unless_it_was_expected
    write("stray.txt", "hello\n")
    out = StringIO.new
    expect = File.join(@tree, "..", "#{File.basename(@tree)}-expect.yml")
    File.write(expect, ["unaccounted: stray.txt"].to_yaml)

    Dir.mktmpdir do |folder|
      pins, downloads = RubySourceTarball.write(folder)
      assert_equal 1, LicenseAudit::CLI.new(["--platform", "x86_64-linux", "--opt-in", "--tree", @tree, "--version", "0.0.0"], out:, pins:, downloads:, readers: TestReaders.all).call
      assert_includes out.string, "VIOLATION: unaccounted: stray.txt"
      assert_equal 0, LicenseAudit::CLI.new(["--platform", "x86_64-linux", "--opt-in", "--tree", @tree, "--version", "0.0.0", "--expect", expect], out: StringIO.new, pins:,
        downloads:, readers: TestReaders.all).call
    end
  ensure
    FileUtils.rm_f(expect)
  end

  # The command's audit of a ruby, such as the release's second audit of
  # each ruby, writes the notices the build wrote: with the LEGAL of the
  # Ruby source the pins name.
  def test_the_commands_notices_hold_the_legal_of_the_source_the_pins_name
    Dir.mktmpdir do |folder|
      pins, downloads = RubySourceTarball.write(folder)
      out = File.join(folder, "out")
      LicenseAudit::CLI.new(["--platform", "x86_64-linux", "--opt-in", "--tree", @tree, "--out", out], out: StringIO.new, pins:, downloads:, readers: TestReaders.all).call

      assert_includes File.read(File.join(out, "NOTICES.txt"), encoding: "UTF-8"), "=== ruby/LEGAL\n\n#{LEGAL.strip}\n"
    end
  end

  # The bytes each mobile ruby's one library holds of what is linked
  # into it, as inputs/licenses.yml's evidence says: Ruby's revision,
  # OpenSSL's version string, libyaml's, BLAKE3's, and libffi's, which
  # move with their pins.
  MOBILE_LIBRARY = YAML.safe_load_file(File.expand_path("../inputs/licenses.yml", __dir__)).fetch("components")
    .select { |component| Array(component["platforms"]).include?("ios") }
    .flat_map { |component| Array(component["embedded"]).map { |embedded| embedded["evidence"] } }.compact.join(" ")

  # Rust's compiler_builtins, part of the standard library that every ruby
  # with a JIT holds, gives a license and texts of its own.
  def test_each_rust_standard_library_gives_the_license_of_its_compiler_builtins
    entries = YAML.safe_load_file(File.expand_path("../inputs/licenses.yml", __dir__)).fetch("components")
      .select { |component| component.fetch("id").start_with?("rust-std-") }

    assert_equal %w[rust-std-android rust-std-macos-linux rust-std-musl rust-std-windows], entries.map { |entry| entry.fetch("id") }.sort
    entries.each do |entry|
      assert_equal ["MIT AND Apache-2.0 WITH LLVM-exception AND (MIT OR Apache-2.0) AND BSD-2-Clause AND Unicode-3.0", %w[rust compiler-builtins]],
        entry.values_at("license", "notice"), entry.fetch("id")
    end
  end

  # What inputs/licenses.yml says marks the library +id+ in a phone's
  # ruby, which moves with its pin.
  def mobile_evidence(id)
    YAML.safe_load_file(File.expand_path("../inputs/licenses.yml", __dir__)).fetch("components")
      .find { |component| component["id"] == id }.fetch("embedded").first.fetch("evidence")
  end

  # A path of Rust's standard library, as YJIT's panic messages carry it
  # into Android's libruby.so.
  ANDROID_RUST = "#{LicenseEvidence.of('rust-std-android')}library/core/src/panicking.rs\0".freeze

  # An iOS ruby's tree: an XCFramework whose +slices+ each carry Ruby's
  # framework, holding +library+ (Ruby's revision and the change to
  # vm_dump.c that Outfit's patch adapted from xord/cruby), and the Ruby
  # it runs, its extensions files there, as CPython's iOS XCFramework
  # does.
  def write_ios_tree(tree, library: "Ruby #{REVISION}\n#{LicenseEvidence.of('xord-cruby')}\n", slices: IosSlices::IOS)
    put = lambda do |path, bytes|
      FileUtils.mkdir_p(File.dirname(File.join(tree, path)))
      File.binwrite(File.join(tree, path), bytes)
    end
    put.call("OutfittedRuby.xcframework/Info.plist", "<plist/>\n")
    slices.each do |slice|
      root = "OutfittedRuby.xcframework/#{slice}"
      framework = "#{root}/OutfittedRuby.framework"
      put.call("#{framework}/OutfittedRuby", library)
      put.call("#{framework}/Info.plist", "<plist/>\n")
      put.call("#{framework}/Headers/ruby.h", "/* ruby */\n")
      put.call("#{framework}/Headers/ruby/internal/ctype.h", "/* not GPL'ed, but ISO C's own */\n")
      put.call("#{root}/outfit.links", "outfittedrubyext.openssl.bundle\tlib/ruby/4.1.0+5/arm64-darwin/openssl.bundle\n")
      put.call("#{root}/privacy/outfittedrubyext.openssl.bundle.xcprivacy", "<plist/>\n")
      put.call("#{root}/lib/ruby/4.1.0+5/arm64-darwin/openssl.bundle", mobile_evidence("openssl-mobile"))
      put.call("#{root}/lib/ruby/4.1.0+5/openssl.rb", "#{LicenseEvidence.of('jdx-ruby-bundled-cert-file')}\n")
      put.call("#{root}/lib/ruby/4.1.0+5/arm64-darwin/psych.bundle", mobile_evidence("libyaml-mobile"))
      put.call("#{root}/lib/ruby/4.1.0+5/set.rb", "class Set; end\n")
      put.call("#{root}/libexec/cert.pem", CaBundles.pinned)
      put.call("#{root}/lib/ruby/gems/4.1.0+5/specifications/csv-3.3.5.gemspec", File.read(File.join(@tree, "lib/ruby/gems/4.1.0+5/specifications/csv-3.3.5.gemspec")))
      put.call("#{root}/lib/ruby/gems/4.1.0+5/gems/csv-3.3.5/lib/csv.rb", "module Csv; end\n")
      put.call("#{root}/lib/ruby/gems/4.1.0+5/gems/csv-3.3.5/LICENSE.txt", "Ruby or BSD-2-Clause\n")
    end
  end

  # An iOS ruby, audited as one ruby with a Ruby tree per slice, each gem
  # one component, and OpenSSL's privacy manifest OpenSSL's.
  def test_an_ios_runtime_accounts_for_the_ruby_of_each_slice
    Dir.mktmpdir do |tree|
      write_ios_tree(tree)
      report = LicenseAudit.new(platform: "ios", tree:, outfit: "0.0.0", readers: TestReaders.all).call

      assert_empty report.violations.map(&:to_s)
      assert_equal 1, report.present.count { |component| component.id == "gem-csv-3.3.5" }
      owners = report.owners.transform_values(&:id)
      assert_equal "gem-csv-3.3.5", owners.fetch("OutfittedRuby.xcframework/ios-arm64-simulator/lib/ruby/gems/4.1.0+5/gems/csv-3.3.5/lib/csv.rb")
      assert_equal "ruby", owners.fetch("OutfittedRuby.xcframework/ios-arm64/OutfittedRuby.framework/OutfittedRuby")
      assert_equal "outfit", owners.fetch("OutfittedRuby.xcframework/ios-arm64/outfit.links")
      assert_equal "ruby", owners.fetch("OutfittedRuby.xcframework/ios-arm64/OutfittedRuby.framework/Headers/ruby.h")
      assert_equal "openssl-mobile", owners.fetch("OutfittedRuby.xcframework/ios-arm64/privacy/outfittedrubyext.openssl.bundle.xcprivacy")
      assert_includes report.embeds.fetch("OutfittedRuby.xcframework/ios-arm64/lib/ruby/4.1.0+5/arm64-darwin/openssl.bundle"), "openssl-mobile"
      %w[ruby openssl-mobile libyaml-mobile ca-certificates xord-cruby].each { |id| assert_includes report.present.map(&:id), id }
    end
  end

  # visionOS's files are the same components' as iOS's, under the names of
  # its slices, and an iOS slice in its ruby is nobody's.
  def test_a_visionos_ruby_accounts_for_its_slices_and_no_other
    Dir.mktmpdir do |folder|
      reports = [IosSlices::VISIONOS, IosSlices::VISIONOS + %w[ios-arm64]].each_with_index.map do |slices, index|
        write_ios_tree(tree = File.join(folder, index.to_s), slices:)
        LicenseAudit.new(platform: "visionos", tree:, outfit: "0.0.0", readers: TestReaders.all).call
      end

      assert_empty reports.first.violations.map(&:to_s)
      %w[ruby openssl-mobile libyaml-mobile ca-certificates xord-cruby].each { |id| assert_includes reports.first.present.map(&:id), id }
      assert_includes rules(reports.last), ["unaccounted", "OutfittedRuby.xcframework/ios-arm64/lib/ruby/4.1.0+5/set.rb"]
    end
  end

  # The build makes the slices that the map's prefixes list, and the audit
  # accounts for those alone: visionOS's files are the same components' as
  # iOS's, and a map that doesn't list its slices fails a ruby that has
  # them.
  def test_an_ios_ruby_accounts_for_visionos_slices_where_the_map_lists_them
    Dir.mktmpdir do |folder|
      write_ios_tree(tree = File.join(folder, "tree"), slices: IosSlices::IOS + IosSlices::VISIONOS)
      reports = [IosSlices::IOS + IosSlices::VISIONOS, IosSlices::IOS].map do |slices|
        map = YAML.safe_load_file(LicenseAudit::MAP)
        map.fetch("platforms").fetch("ios").merge!(IosSlices.map(*slices).fetch("platforms").fetch("ios"))
        File.write(path = File.join(folder, "map.yml"), map.to_yaml)
        LicenseAudit.new(platform: "ios", tree:, map: path, outfit: "0.0.0", readers: TestReaders.all).call
      end

      assert_empty reports.first.violations.map(&:to_s)
      assert_equal %w[openssl-mobile ruby], ["privacy/outfittedrubyext.openssl.bundle.xcprivacy", "lib/ruby/4.1.0+5/set.rb"]
        .map { |path| reports.first.owners.fetch("OutfittedRuby.xcframework/xros-arm64-simulator/#{path}").id }
      assert_includes rules(reports.last), ["unaccounted", "OutfittedRuby.xcframework/xros-arm64/lib/ruby/4.1.0+5/set.rb"]
      assert_empty reports.last.violations.map(&:path).grep_v(%r{\AOutfittedRuby\.xcframework/xros-arm64(?:-simulator)?/})
    end
  end

  # The violations of the ruby in +tree+, its platform's opt-in ruby, that
  # name GMP's files or a file that needs them.
  def gmp_violations(platform, tree)
    report = LicenseAudit.new(platform:, tree:, outfit: "0.0.0", opt_in: true, readers: TestReaders.all).call
    [report, report.violations.map(&:to_s)]
  end

  # An app's build makes a framework of the GMP in each slice of an iOS
  # opt-in ruby, and Ruby's library needs it by that framework's name,
  # which the slice's outfit.links gives with the library's path.
  def test_an_ios_opt_in_rubys_library_needs_gmp_by_the_name_of_its_framework
    Dir.mktmpdir do |tree|
      gmp = "@rpath/OutfittedRubyGMP.framework/OutfittedRubyGMP"
      system = "/usr/lib/libSystem.B.dylib"
      write_ios_tree(tree, library: Binaries.macho(needed: [system, gmp], platform: "ios", install_name: "@rpath/OutfittedRuby.framework/OutfittedRuby",
        payload: "Ruby #{REVISION}\n#{LicenseEvidence.of('xord-cruby')}\n"))
      slices = %w[ios-arm64 ios-arm64-simulator].map { |slice| File.join(tree, "OutfittedRuby.xcframework", slice) }
      library = Binaries.macho(needed: [system], platform: "ios", install_name: gmp, payload: "GNU MP: Cannot allocate memory\n#{LicenseEvidence.of('gmp-ios')}")
      slices.each { |slice| File.binwrite(File.join(slice, "lib", "libgmp.dylib"), library) }

      _, unlisted = gmp_violations("ios", tree)
      assert(unlisted.any? { |violation| violation.include?("needs #{gmp}, which neither") })

      slices.each { |slice| File.write(File.join(slice, "outfit.links"), "OutfittedRubyGMP\tlib/libgmp.dylib\n", mode: "a") }
      report, listed = gmp_violations("ios", tree)

      assert_empty listed
      assert_equal "gmp-ios", report.owners.fetch("OutfittedRuby.xcframework/ios-arm64/lib/libgmp.dylib").id
      %w[ios-arm64 ios-arm64-simulator].map { |slice| "OutfittedRuby.xcframework/#{slice}" }.each do |slice|
        assert_equal "#{slice}/lib/libgmp.dylib", report.links.fetch("#{slice}/OutfittedRuby.framework/OutfittedRuby").fetch(gmp)
      end
    end
  end

  # An Android opt-in ruby's GMP is a native library of the AAR beside the
  # libruby.so that needs it.
  def test_an_android_opt_in_rubys_library_needs_the_gmp_beside_it
    Dir.mktmpdir do |tree|
      entries = {
        "AndroidManifest.xml" => "<manifest/>\n",
        "jni/x86_64/libruby.so" => Binaries.elf(needed: %w[libgmp.so libc.so], payload: "ruby 4.1.0preview1 (revision #{REVISION}) #{ANDROID_RUST}"),
        "jni/x86_64/libgmp.so" => Binaries.elf(needed: %w[libc.so], payload: "GNU MP: Cannot allocate memory\n#{LicenseEvidence.of('gmp-android')}"),
        "jni/x86_64/libopenssl.so" => Binaries.elf(needed: %w[libc.so], payload: "#{mobile_evidence('openssl-mobile')} #{LicenseEvidence.of('jdx-ruby-certificates')}"),
      }
      File.binwrite(File.join(tree, "OutfittedRuby.aar"), ZipArchive.bytes(entries.merge(entries.transform_keys { |name| name.sub("x86_64", "arm64-v8a") })))
      File.write(File.join(tree, "outfit.links"), { "arm64-v8a" => "aarch64", "x86_64" => "x86_64" }.map do |abi, cpu|
        "#{abi}\tlibopenssl.so\tlib/ruby/4.1.0+5/#{cpu}-linux-android/openssl.so\n"
      end.join)

      report, violations = gmp_violations("android", tree)

      assert_empty violations
      assert_equal "gmp-android", report.owners.fetch("OutfittedRuby.aar!jni/x86_64/libgmp.so").id
      assert_equal "OutfittedRuby.aar!jni/x86_64/libgmp.so", report.links.fetch("OutfittedRuby.aar!jni/x86_64/libruby.so").fetch("libgmp.so")
      assert_equal "OutfittedRuby.aar!jni/arm64-v8a/libgmp.so", report.links.fetch("OutfittedRuby.aar!jni/arm64-v8a/libruby.so").fetch("libgmp.so")

      default = LicenseAudit.new(platform: "android", tree:, outfit: "0.0.0", readers: TestReaders.all).call
      assert_includes rules(default), ["unaccounted", "OutfittedRuby.aar!jni/x86_64/libgmp.so"]
    end
  end

  # The framework of an iOS ruby whose library holds the change to
  # vm_dump.c that Outfit's patch adapted from xord/cruby.
  XORD_FRAMEWORK = "OutfittedRuby.xcframework/ios-arm64/OutfittedRuby.framework/OutfittedRuby"

  # The audit of an iOS ruby whose library holds xord/cruby's code,
  # against inputs/licenses.yml with the entry xord-cruby changed by
  # +change+, and the notices and SBOM written from it.
  def audit_ios(&change)
    Dir.mktmpdir do |directory|
      tree = File.join(directory, "tree")
      write_ios_tree(tree)
      map = YAML.safe_load_file(LicenseAudit::MAP)
      change&.call(map.fetch("components").find { |component| component.fetch("id") == "xord-cruby" })
      File.write(map_path = File.join(directory, "map.yml"), map.to_yaml)
      run = LicenseAudit.new(platform: "ios", tree:, map: map_path, outfit: "0.0.0", readers: TestReaders.all)
      report = run.call
      notices = LicenseAudit::Notices.new(report, origin: ORIGIN, map: run.map, version: run.ruby_version, legal: LEGAL)
      [report, notices, LicenseAudit::Spdx.new(report, origin: ORIGIN, created: Time.utc(2026, 12, 13)).to_h]
    end
  end

  def relationships(sbom)
    sbom.fetch("relationships").map { |relationship| relationship.values_at("spdxElementId", "relationshipType", "relatedSpdxElement") }
  end

  def file_id(sbom, path)
    sbom.fetch("files").find { |file| file.fetch("fileName") == "./#{path}" }.fetch("SPDXID")
  end

  # The library of an iOS ruby holds code that Outfit's patch for
  # vm_dump.c adapted from xord/cruby, under MIT, whose notice its
  # NOTICES carries, and whose license its SBOM gives that file.
  def test_an_ios_ruby_lists_the_code_adapted_from_xord_cruby_with_its_notice
    report, notices, sbom = audit_ios
    adapted = report.present.find { |component| component.id == "xord-cruby" }

    assert_empty report.violations.map(&:to_s)
    assert adapted, "the iOS ruby lists xord/cruby's code"
    assert_equal ["OutfittedRuby.xcframework/ios-arm64-simulator/OutfittedRuby.framework/OutfittedRuby", XORD_FRAMEWORK], report.embedded_in(adapted)
    assert_equal "MIT", sbom.fetch("packages").find { |package| package["name"] == adapted.name }.fetch("licenseConcluded")
    assert_includes relationships(sbom), [file_id(sbom, XORD_FRAMEWORK), "STATIC_LINK", "SPDXRef-Package-xord-cruby"]
    assert_includes notices.text, "License text: xord-cruby/, below"
    assert_includes notices.text, "=== xord-cruby/LICENSE\n\nCRuby CocoaPod\n\nCopyright (c) 2014 xord.org\n"
    assert_empty notices.missing_copyrights
  end

  # The audit fails an iOS ruby built with the patch until an entry the
  # ruby holds lists it under MIT, with a notice that carries xord.org's
  # copyright line.
  def test_the_audit_fails_an_ios_ruby_that_holds_xord_cruby_s_code_without_its_entry
    unlisted, = audit_ios { |entry| entry.delete("patches") }
    relicensed, = audit_ios { |entry| entry["license"] = "BSD-2-Clause" }
    report, notices, = audit_ios { |entry| entry["notice"] = "jdx-ruby" }

    assert_equal [["snippet", "4.1/vm-dump-without-system.patch"]], snippet_rules(unlisted)
    assert_includes snippet_rules(relicensed), ["snippet", "4.1/vm-dump-without-system.patch"]
    assert_includes LicenseAudit.problems(report, notices),
      "missing-copyright: 4.1/vm-dump-without-system.patch: the notices of xord-cruby carry no \"2014 xord.org\""
  end

  # The file of this repository's code that holds the stub sys/vnode.h
  # that Outfit's build takes from xord/cruby, as a snippet.
  VNODE_SNIPPET = "tasks/ruby_builder/ios_cross_build.rb"

  # The code that builds a ruby holds code of another project, as its
  # SPDX snippet says, which only the iOS ruby is compiled against, so
  # the audit fails an iOS ruby until an entry that lists the file lists
  # it under the snippet's license, and leaves the other platforms'
  # rubies to the entries that list the file for them.
  def test_the_audit_fails_an_ios_ruby_whose_build_code_holds_xord_cruby_s_code_without_its_entry
    listed, = audit_ios
    unlisted, = audit_ios { |entry| entry.delete("build_files") }
    relicensed, = audit_ios { |entry| entry["license"] = "BSD-2-Clause" }
    musl, = audit_musl

    assert_includes listed.snippets.map(&:path), VNODE_SNIPPET
    assert_equal [["snippet", VNODE_SNIPPET]], snippet_rules(unlisted)
    assert_equal [["snippet", "4.1/vm-dump-without-system.patch"], ["snippet", VNODE_SNIPPET]].sort, snippet_rules(relicensed).sort
    refute_includes musl.snippets.map(&:path), VNODE_SNIPPET
    assert_empty snippet_rules(musl)
  end

  # A snippet in the build code that no entry of the map lists, on any
  # platform, is code of another project that no ruby's notices carry,
  # so it fails every ruby until a person maps it.
  def test_the_audit_fails_every_ruby_whose_build_code_holds_a_snippet_no_entry_lists
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "tasks/ruby_builder"))
      tag = LicenseAudit::Snippet::SPDX
      File.write(File.join(root, "tasks/ruby_builder/adapted.rb"), <<~RUBY)
        # #{tag}SnippetBegin
        # #{tag}License-Identifier: MIT
        # #{tag}SnippetCopyrightText: Someone Else
        ADAPTED = 1
        # #{tag}SnippetEnd
      RUBY
      report, = audit_musl(root:)

      assert_equal [["snippet", "tasks/ruby_builder/adapted.rb"]], snippet_rules(report)
    end
  end

  # The code of this repository that reads a ruby, on the computer that
  # builds it, and puts nothing into it.
  READS_RUBIES = %w[lib/outfit/ruby_contents.rb].freeze

  # The audit reads the snippets of the files under tasks/ruby_builder/
  # only, so a snippet in another file of this repository's code would
  # reach no notice, unless that code puts nothing into a ruby.
  def test_every_snippet_in_this_repository_s_code_is_in_code_the_audit_reads_or_in_code_that_only_reads_rubies
    code = Dir.glob("{tasks,lib}/**/*.rb", base: LicenseAudit::ROOT).select do |path|
      LicenseAudit::Snippet.in(File.read(File.join(LicenseAudit::ROOT, path)), path).any?(&:license)
    end

    assert_includes code, VNODE_SNIPPET
    assert_equal READS_RUBIES, code.reject { |path| File.fnmatch?(LicenseAudit::BUILD_CODE, path, File::FNM_PATHNAME) }
  end

  # An Android ruby's AAR is a zip; the app ships what it holds, so
  # the audit reads each entry as AAR!ENTRY, and finds a copyleft
  # library's code in one as it would in a file. One of Ruby's own
  # extensions there, which the ruby's outfit.links names, is read as
  # the file the app's Ruby has it as, and belongs to Ruby; Ruby's own
  # library, which it links from libdir, is read in the AAR.
  def test_an_aar_is_audited_by_what_it_holds
    Dir.mktmpdir do |tree|
      aar = File.join(tree, "OutfittedRuby.aar")
      library = Binaries.elf(needed: %w[liblog.so libz.so libdl.so libm.so libc.so], payload: "ruby 4.1.0preview1 (revision #{REVISION}) #{ANDROID_RUST}")
      extension = -> (payload) { Binaries.elf(needed: %w[libc.so], payload:) }
      openssl = "liboutfittedrubyext.4.1.0+5.x86_64-linux-android.openssl.so"
      psych = "liboutfittedrubyext.4.1.0+5.x86_64-linux-android.psych.so"
      entries = {
        "AndroidManifest.xml" => "<manifest/>\n",
        "jni/x86_64/libruby.so" => library,
        "jni/x86_64/#{openssl}" => extension.call("#{mobile_evidence('openssl-mobile')} #{LicenseEvidence.of('jdx-ruby-certificates')}"),
        "jni/x86_64/#{psych}" => extension.call(mobile_evidence("libyaml-mobile")),
      }
      File.binwrite(aar, ZipArchive.bytes(entries))
      File.write(File.join(tree, "outfit.links"), "x86_64\tlibruby.so\tlib/libruby.so\n" \
        "x86_64\t#{openssl}\tlib/ruby/4.1.0+5/x86_64-linux-android/openssl.so\n" \
        "x86_64\t#{psych}\tlib/ruby/4.1.0+5/x86_64-linux-android/psych.so\n")

      report = LicenseAudit.new(platform: "android", tree:, outfit: "0.0.0", readers: TestReaders.all).call

      assert_empty report.violations.map(&:to_s)
      assert_equal "ruby", report.owners.fetch("OutfittedRuby.aar!jni/x86_64/libruby.so").id
      assert_equal "outfit", report.owners.fetch("OutfittedRuby.aar!AndroidManifest.xml").id
      assert_equal "ruby", report.owners.fetch("lib/ruby/4.1.0+5/x86_64-linux-android/openssl.so").id
      assert_equal :system, report.links.fetch("OutfittedRuby.aar!jni/x86_64/libruby.so").fetch("liblog.so")
      %w[ruby openssl-mobile libyaml-mobile rust-std-android bionic-startup].each { |id| assert_includes report.present.map(&:id), id }
      sbom = LicenseAudit::Spdx.new(report, origin: ORIGIN, created: Time.utc(2026, 10, 28)).to_h
      assert_includes sbom.fetch("files").map { |file| file.fetch("fileName") }, "./OutfittedRuby.aar!jni/x86_64/libruby.so"

      entries["jni/x86_64/libruby.so"] = Binaries.elf(needed: %w[libc.so], payload: "#{MOBILE_LIBRARY} yescrypt-ROMhash")
      File.binwrite(aar, ZipArchive.bytes(entries))
      tampered = LicenseAudit.new(platform: "android", tree:, outfit: "0.0.0", readers: TestReaders.all).call
      assert_includes rules(tampered), ["static-copyleft", "OutfittedRuby.aar!jni/x86_64/libruby.so"]
    end
  end

  # The tools that read compiled files are LLVM's, in the folder
  # OUTFIT_LLVM gives, and otherwise those of the computer's system.
  def test_the_audit_reads_compiled_files_with_llvms_tools_where_outfit_llvm_names_them
    llvm = LicenseAudit.readers(env: { "OUTFIT_LLVM" => "llvm/bin" }, windows: true, ruby_platform: "x64-mingw-ucrt")

    assert_equal Outfit::Binary::Readers.llvm("llvm/bin"), llvm
    assert_equal Outfit::Binary::Readers.local("linux"), LicenseAudit.readers(env: { "OUTFIT_LLVM" => "" }, windows: false, ruby_platform: "x86_64-linux")
  end

  def test_without_llvm_the_audit_reads_compiled_files_with_the_tools_of_the_computers_system
    {
      "x86_64-linux" => ["linux", false],
      "arm64-darwin25" => ["darwin", false],
      "x64-mingw-ucrt" => ["windows", true],
    }.each do |ruby_platform, (system, windows)|
      assert_equal Outfit::Binary::Readers.local(system), LicenseAudit.readers(env: {}, windows:, ruby_platform:), ruby_platform
    end
  end

  def test_the_audit_reads_compiled_files_with_the_tools_of_this_computers_system_unless_told_otherwise
    assert_equal Outfit::Binary::Readers.local(TestReaders.os), LicenseAudit.readers(env: {})
  end

  # The files a default ruby's build leaves out are the copies of code
  # under a license allowed only in the opt-in ruby; the other files of
  # code under that license, and the files under a license the default
  # ruby may hold, stay.
  def test_the_files_the_default_ruby_leaves_out_are_the_copies_of_code_only_the_opt_in_ruby_may_hold
    credit = { "paths" => ["lib/rdoc/icons"], "license" => "CC-BY-2.5", "files" => ["{prefix}lib/ruby/{abi}/rdoc/icons/*"] }
    text = "= LEGAL\n\n[lib/rdoc/icons]\n[lib/new]\n\n  Under the {CC-BY}[https://creativecommons.org/licenses/by/2.5/].\n\n[lib/did_you_mean]\n\n  Under the MIT License.\n"
    write("lib/ruby/4.1.0+5/new/icon.png", "an icon")
    write("lib/ruby/4.1.0+5/rdoc/icons/old.png", "another icon")
    write("lib/ruby/4.1.0+5/did_you_mean.rb", "module DidYouMean; end\n")

    Dir.mktmpdir do |folder|
      RubySourceTarball.write(folder, { "LEGAL" => text, "lib/new/icon.png" => "an icon" })
      audit_run = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, map: map_with_legal([credit, DID_YOU_MEAN]), outfit: "0.0.0",
        opt_in: false, readers: TestReaders.all, legal: text, source: File.join(folder, "ruby.tar.gz"))

      assert_equal({ "lib/ruby/4.1.0+5/new/icon.png" => "lib/new/icon.png" }, audit_run.opt_in_only(audit_run.call))
    end
  end

  # An Android library is a zip that unzip lists and reads, and the
  # audit says what unzip said when it can't.
  def test_an_aar_that_unzip_cannot_list_stops_the_audit_with_unzips_reason
    Dir.mktmpdir do |tree|
      File.binwrite(File.join(tree, "OutfittedRuby.aar"), "not a zip\n")

      error = assert_raises(RuntimeError) { LicenseAudit.new(platform: "android", tree:, outfit: "0.0.0", readers: TestReaders.all).call }
      assert_match(/\Aunzip could not list #{Regexp.escape(File.join(File.expand_path(tree), 'OutfittedRuby.aar'))}: \S/, error.message)
    end
  end

  def test_an_aar_with_an_entry_that_unzip_cannot_read_stops_the_audit_with_unzips_reason
    Dir.mktmpdir do |tree|
      File.binwrite(File.join(tree, "OutfittedRuby.aar"), ZipArchive.bytes("AndroidManifest.xml" => "<manifest/>\n").sub("<manifest/>", "<MANIFEST/>"))

      error = assert_raises(RuntimeError) { LicenseAudit.new(platform: "android", tree:, outfit: "0.0.0", readers: TestReaders.all).call }
      assert_match(/\Aunzip could not read AndroidManifest\.xml from #{Regexp.escape(File.join(File.expand_path(tree), 'OutfittedRuby.aar'))}: \S/, error.message)
    end
  end

  # Without an outfit.links, an AAR's entries keep the names they have in
  # it, and Ruby's library is still Ruby's.
  def test_an_aar_with_no_list_of_links_is_audited_by_the_names_of_its_entries
    Dir.mktmpdir do |tree|
      library = Binaries.elf(needed: %w[liblog.so libz.so libdl.so libm.so libc.so], payload: "ruby 4.1.0preview1 (revision #{REVISION}) #{ANDROID_RUST}")
      File.binwrite(File.join(tree, "OutfittedRuby.aar"), ZipArchive.bytes("AndroidManifest.xml" => "<manifest/>\n", "jni/x86_64/libruby.so" => library))

      report = LicenseAudit.new(platform: "android", tree:, outfit: "0.0.0", readers: TestReaders.all).call

      assert_equal %w[OutfittedRuby.aar!AndroidManifest.xml OutfittedRuby.aar!jni/x86_64/libruby.so], report.owners.keys
    end
  end

  # A Windows program that refers to a side-by-side assembly runs only where
  # the assembly's manifest is in the ruby, beside it or in a folder
  # of the assembly's name.
  def test_a_program_that_names_a_side_by_side_assembly_needs_its_manifest_in_the_ruby
    assembly = '<dependentAssembly><assemblyIdentity type="win32" name="ruby_builtin_dlls" /></dependentAssembly>'
    write("tools/helper.dll", Binaries.pe(needed: %w[KERNEL32.dll], payload: assembly))
    missing = "unresolved: tools/helper.dll: names the side-by-side assembly ruby_builtin_dlls, whose manifest is not in the ruby"

    assert_includes audit.violations.map(&:to_s), missing
    write("tools/ruby_builtin_dlls/ruby_builtin_dlls.manifest", "<assembly/>\n")
    refute_includes audit.violations.map(&:to_s), missing
    FileUtils.rm_rf(File.join(@tree, "tools/ruby_builtin_dlls"))
    write("tools/ruby_builtin_dlls.manifest", "<assembly/>\n")
    refute_includes audit.violations.map(&:to_s), missing
  end

  def test_a_program_in_the_rubys_top_folder_finds_the_manifest_of_its_assembly_there_too
    assembly = '<dependentAssembly><assemblyIdentity type="win32" name="ruby_builtin_dlls" /></dependentAssembly>'
    write("helper.dll", Binaries.pe(needed: %w[KERNEL32.dll], payload: assembly))
    missing = "unresolved: helper.dll: names the side-by-side assembly ruby_builtin_dlls, whose manifest is not in the ruby"

    assert_includes audit.violations.map(&:to_s), missing
    write("ruby_builtin_dlls.manifest", "<assembly/>\n")
    refute_includes audit.violations.map(&:to_s), missing
  end

  # A copyleft library's bytes may be in a file the map says the library
  # is linked into, which the policy then judges; in any other, they
  # fail the audit.
  def test_a_copyleft_librarys_bytes_may_be_in_a_file_the_map_says_it_is_linked_into
    write("tools/linked-program", Binaries.elf(payload: "linked-program 1.0 linked-lgpl 2.0"))
    signatures = [{ "component" => "linked-lgpl", "bytes" => ["linked-lgpl 2.0"] }]

    assert_empty audit_with([LINKED, LINKED_LGPL], signatures:).violations.map(&:to_s)
    unlisted = audit_with([LINKED, LINKED_LGPL.merge("embedded" => [{ "files" => ["tools/other"], "evidence" => "linked-lgpl 2.0" }])], signatures:)
    assert_includes rules(unlisted), ["static-copyleft", "tools/linked-program"]
  end

  # A library a map describes in one entry for each platform's file
  # names, as GMP's, may hold its bytes in the shared library of any of
  # those entries, which its signature lists.
  def test_a_copyleft_librarys_bytes_may_be_in_each_of_its_entries_shared_library
    write("tools/libshared.so", Binaries.elf(payload: "linked-lgpl 2.0"))
    shared = LINKED_LGPL.merge("id" => "shared-lgpl-other", "kind" => "shared_library", "ships" => "tools/libshared.so",
      "files" => ["tools/libshared.so"], "binaries" => ["tools/libshared.so"], "embedded" => [{ "files" => ["tools/libshared.so"], "evidence" => "linked-lgpl 2.0" }])
    signature = { "component" => "shared-lgpl", "bytes" => ["linked-lgpl 2.0"] }

    assert_includes rules(audit_with([shared], signatures: [signature])), ["static-copyleft", "tools/libshared.so"]
    refute_includes rules(audit_with([shared], signatures: [signature.merge("also" => ["shared-lgpl-other"])])), ["static-copyleft", "tools/libshared.so"]
  end

  # The command's audit of this test's tree, with the pins and Ruby's
  # source of RubySourceTarball, and with the +expectation+ lines, if
  # any, as the violations --expect lists. Returns the exit status and what
  # the command printed.
  def run_command(*arguments, expectation: nil)
    Dir.mktmpdir do |folder|
      pins, downloads = RubySourceTarball.write(folder)
      arguments += ["--expect", File.join(folder, "expect.yml").tap { |path| File.write(path, expectation.to_yaml) }] if expectation
      out = StringIO.new
      status = LicenseAudit::CLI.new(["--platform", "x86_64-linux", "--opt-in", "--tree", @tree, *arguments], out:, pins:, downloads:, readers: TestReaders.all).call
      [status, out.string]
    end
  end

  def test_the_command_needs_a_platform
    error = assert_raises(OptionParser::MissingArgument) { LicenseAudit::CLI.new(["--tree", @tree], out: StringIO.new).call }

    assert_equal "missing argument: --platform", error.message
  end

  def test_the_command_says_when_a_platform_ships_no_lgpl_library
    Dir.mktmpdir do |directory|
      out = StringIO.new

      assert_equal 0, LicenseAudit::CLI.new(["--platform", "x86_64-linux", "--sources", directory], out:, downloads: File.join(directory, "downloads")).call
      assert_equal "x86_64-linux ships no LGPL library\n", out.string
      assert_empty Dir.children(directory)
    end
  end

  def test_the_command_writes_the_sbom_and_notices_into_the_tree_it_audits_when_told_to
    write("stray.txt", "hello\n")
    status, = run_command("--write")

    assert_equal 1, status
    assert_path_exists File.join(@tree, "notices/NOTICES.txt")
    assert_equal "SPDX-2.3", JSON.parse(File.read(File.join(@tree, "notices/sbom.spdx.json"))).fetch("spdxVersion")
  end

  def test_the_command_leaves_the_tree_as_it_is_unless_told_to_write
    _status, = run_command

    refute_path_exists File.join(@tree, "notices")
  end

  # A violation the expectation lists, by the start of its line, is
  # expected: the command prints it as such and passes.
  def test_the_command_passes_a_tree_whose_every_violation_was_expected
    write("stray.txt", "hello\n")
    status, out = run_command(expectation: ["unaccounted: stray"])

    assert_equal 0, status
    assert_includes out, "expected: unaccounted: stray.txt: belongs to no component"
    refute_includes out, "VIOLATION"
  end

  def test_the_command_fails_a_tree_with_a_violation_nobody_expected
    write("stray.txt", "hello\n")
    write("other.txt", "hello\n")
    status, out = run_command(expectation: ["unaccounted: stray.txt"])

    assert_equal 1, status
    assert_includes out, "expected: unaccounted: stray.txt: belongs to no component"
    assert_includes out, "VIOLATION: unaccounted: other.txt: belongs to no component"
  end

  def test_the_command_fails_a_tree_that_lacks_a_violation_that_was_expected
    status, out = run_command(expectation: ["unaccounted: stray.txt"])

    assert_equal 1, status
    assert_includes out, "EXPECTED BUT NOT FOUND: unaccounted: stray.txt\n"
  end

  # Components that no ruby holds, for the rules of the policy that the
  # entries of the license map don't reach: files under MPL-2.0, a
  # program, a library, and the source of a library under the LGPL.
  MPL = {
    "id" => "mpl-files",
    "name" => "Files under the MPL",
    "version" => "1.0",
    "license" => "MPL-2.0",
    "kind" => "files",
    "download" => "https://example.com/mpl",
    "ships" => "tools/mpl/",
    "platforms" => ["x86_64-linux"],
    "files" => ["tools/mpl/**"],
  }.freeze
  LGPL_PROGRAM = {
    "id" => "lgpl-program",
    "name" => "A program under the LGPL",
    "version" => "2.0",
    "license" => "LGPL-2.1-only",
    "kind" => "program",
    "download" => "https://example.com/linked-lgpl",
    "source" => "linked-lgpl",
    "ships" => "tools/lgpl-program",
    "platforms" => ["x86_64-linux"],
    "files" => ["tools/lgpl-program"],
    "binaries" => ["tools/lgpl-program"],
  }.freeze
  LGPL_LIBRARY = LGPL_PROGRAM.merge("id" => "lgpl-library", "kind" => "shared_library", "ships" => "lib/liblgpl.so", "files" => ["lib/liblgpl.so"],
    "binaries" => ["lib/liblgpl.so"]).freeze
  LGPL_SOURCE = LGPL_PROGRAM.merge("id" => "lgpl-source", "kind" => "source", "ships" => "notices/sources/linked-lgpl/", "files" => ["notices/sources/linked-lgpl/**", "stray-source/**"])
    .except("binaries").freeze

  def policy_violations(components, opt_in: true)
    audit_with(components, opt_in:).violations.map(&:to_s).grep(/\Apolicy:/)
  end

  # The policy lets files under a file-level license, such as MPL-2.0,
  # ship only as files, unmodified.
  def test_files_under_a_file_level_license_ship_only_as_files
    write("tools/mpl/LICENSE", "pretend license\n")

    assert_empty policy_violations([MPL])
    assert_equal ["policy: tools/mpl/LICENSE: mpl-files is MPL-2.0, allowed only for unmodified files, but ships as program"], policy_violations([MPL.merge("kind" => "program")])
    assert_equal ["policy: tools/mpl/LICENSE: mpl-files is MPL-2.0, which the policy allows only in the opt-in ruby"], policy_violations([MPL], opt_in: false)
  end

  # An LGPL library ships as a separate shared library, or linked into
  # a program whose source Outfit publishes.
  def test_a_program_under_the_lgpl_that_nothing_is_linked_into_fails
    write("tools/lgpl-program", Binaries.elf(needed: %w[libc.so.6]))

    assert_equal ["policy: tools/lgpl-program: lgpl-program is LGPL-2.1-only, allowed only as a separate shared library, but ships as program"], policy_violations([LGPL_PROGRAM])
  end

  def test_a_shared_library_under_the_lgpl_needs_its_source_published
    write("lib/liblgpl.so", Binaries.elf(needed: %w[libc.so.6]))

    assert_empty policy_violations([LGPL_LIBRARY])
    assert_equal ["policy: lib/liblgpl.so: lgpl-library is LGPL-2.1-only and needs a source pin in inputs/sources.yml"], policy_violations([LGPL_LIBRARY.except("source")])
  end

  def test_a_shared_library_under_the_lgpl_may_not_be_compiled_into_a_file_it_does_not_own
    write("lib/liblgpl.so", Binaries.elf(needed: %w[libc.so.6]))
    write("tools/other", Binaries.elf(payload: "lgpl-library 2.0"))
    compiled_in = LGPL_LIBRARY.merge("embedded" => [{ "files" => ["tools/other"], "evidence" => "lgpl-library 2.0" }])

    assert_equal ["policy: lib/liblgpl.so: lgpl-library is LGPL-2.1-only and is compiled into a file it does not own"], policy_violations([compiled_in])
  end

  def test_an_lgpl_library_linked_into_a_program_needs_its_own_source_published_as_well
    write("tools/linked-program", Binaries.elf(payload: "linked-program 1.0 linked-lgpl 2.0"))

    assert_equal ["policy: tools/linked-program: linked-lgpl is LGPL-2.1-only and needs a source pin in inputs/sources.yml"], policy_violations([LINKED, LINKED_LGPL.except("source")])
  end

  # The source an LGPL library asks for is source of a pin Outfit
  # publishes, in notices/sources/, where no program loads it.
  def test_the_source_of_an_lgpl_library_belongs_in_the_sources_folder_and_to_a_pin
    write("notices/sources/linked-lgpl/linked-lgpl.tar.gz", "pretend source")

    assert_empty policy_violations([LGPL_SOURCE])
    assert_equal ["policy: notices/sources/linked-lgpl/linked-lgpl.tar.gz: lgpl-source is the source of nothing inputs/sources.yml pins"], policy_violations([LGPL_SOURCE.except("source")])
  end

  def test_source_outside_the_sources_folder_or_compiled_fails
    write("notices/sources/linked-lgpl/linked-lgpl.so", Binaries.elf(needed: %w[libc.so.6]))
    write("stray-source/linked-lgpl.tar.gz", "pretend source")
    problem = "lgpl-source is source, so this file must be a file of notices/sources/ that is not compiled code"

    assert_equal ["policy: notices/sources/linked-lgpl/linked-lgpl.so: #{problem}", "policy: stray-source/linked-lgpl.tar.gz: #{problem}"], policy_violations([LGPL_SOURCE])
  end

  # A bundled gem owns the files RubyGems installs for it, and a default
  # gem, which Ruby's library holds the code of, its specification.
  def test_a_default_gem_owns_its_specification_and_a_bundled_gem_its_folder
    write_gem("ostruct", "0.6.1", ["Ruby", "BSD-2-Clause"], default: true)
    report = audit
    default, bundled = %w[gem-ostruct-0.6.1 gem-csv-3.3.5].map { |id| report.present.find { |component| component.id == id } }

    assert_empty report.violations.map(&:to_s)
    assert_equal ["ostruct (default gem)", "Ruby's default gem; its code is in lib/ruby/4.1.0+5", "lib/ruby/gems/4.1.0+5/gems/ostruct-0.6.1"],
      [default.name, default.ships, default.gem_dir]
    assert_equal ["csv (bundled gem)", "files under lib/ruby/gems/4.1.0+5/gems/csv-3.3.5", "lib/ruby/gems/4.1.0+5/gems/csv-3.3.5"], [bundled.name, bundled.ships, bundled.gem_dir]
    assert_same default, report.owners.fetch("lib/ruby/gems/4.1.0+5/specifications/default/ostruct-0.6.1.gemspec")
    assert_same bundled, report.owners.fetch("lib/ruby/gems/4.1.0+5/specifications/csv-3.3.5.gemspec")
  end

  def notices_for(report = audit, legal: LEGAL)
    LicenseAudit::Notices.new(report, origin: ORIGIN, map: YAML.safe_load_file(LicenseAudit::MAP), version: "0.0.0", legal:)
  end

  # A gem that ships no license file has its text where inputs/licenses.yml
  # says, or in Ruby's COPYING or LEGAL when its license is Ruby's or
  # its code is among what LEGAL lists.
  def test_the_notices_find_the_license_text_of_a_gem_that_ships_none
    write_gem("minitest", "5.25.5", ["MIT"], license_file: false)
    write_gem("prism", "1.4.0", ["MIT"], license_file: false)
    write_gem("did_you_mean", "2.0.0", ["MIT"], license_file: false)
    write_gem("unlisted", "1.0.0", ["MIT"], license_file: false)
    notices = notices_for(legal: "= LEGAL\n\n[lib/did_you_mean]\n\n  Under the MIT License.\n")

    assert_includes notices.text, "minitest (bundled gem)\n  Version: 5.25.5\n  License: MIT\n  Ships as: files under lib/ruby/gems/4.1.0+5/gems/minitest-5.25.5\n" \
      "  Source: https://rubygems.org/gems/minitest/versions/5.25.5\n  License text: lib/ruby/gems/4.1.0+5/gems/minitest-5.25.5/README.rdoc\n"
    assert_includes notices.text, "  Source: https://rubygems.org/gems/prism/versions/1.4.0\n  License text: prism/, below\n"
    assert_includes notices.text, "  Source: https://rubygems.org/gems/did_you_mean/versions/2.0.0\n  License text: Ruby's LEGAL, in ruby/, below\n"
    assert_includes notices.text, "  Source: https://rubygems.org/gems/unlisted/versions/1.0.0\n  License text: MISSING\n"
    assert_equal ["gem-unlisted-1.0.0"], notices.missing
  end

  # The source of a component whose license asks for it is Outfit's to
  # publish, so the notices of a ruby that holds one say where, and the
  # notices of a ruby that holds none leave the section out.
  def test_the_notices_say_where_outfit_publishes_the_source_of_a_component_whose_license_asks_for_it
    write("tools/offer/COPYING", "pretend license\n")
    published = notices_for(audit_with([OFFER])).text

    assert_includes published, "SOURCE THAT OUTFIT PUBLISHES\n\nFiles under the GPL, version 3.0, is licensed under\nZlib AND GPL-2.0-or-later. It ships as tools/offer/.\n"
    assert_includes published, "#{ORIGIN.releases}/download/TAG/ruby-0.0.0.x86_64_linux_optin.sources.tar.gz\n"
    assert_includes published, "and its authors publish it at https://example.com/offer.\n"
    refute_includes notices_for.text, "SOURCE THAT OUTFIT PUBLISHES"
  end

  # An unaccounted file that holds a component's code is no file of the
  # SBOM, which relates only the files it lists.
  def test_the_sbom_relates_only_the_files_it_lists
    write("tools/linked-program", Binaries.elf(payload: "linked-program 1.0 linked-lgpl 2.0"))
    report = audit_with([LINKED_LGPL])
    sbom = LicenseAudit::Spdx.new(report, origin: ORIGIN, created: Time.utc(2026, 12, 13)).to_h
    unaccounted = "SPDXRef-File-#{Digest::SHA256.hexdigest('tools/linked-program')[0, 16]}"
    linked = sbom.fetch("relationships").select { |relationship| relationship.fetch("relationshipType") == "STATIC_LINK" }

    assert_includes rules(report), ["unaccounted", "tools/linked-program"]
    refute_includes sbom.fetch("files").map { |file| file.fetch("SPDXID") }, unaccounted
    assert_includes report.present.map(&:id), "linked-lgpl"
    refute_empty linked
    refute_includes linked.map { |relationship| relationship.fetch("spdxElementId") }, unaccounted
  end

  # A file no component owns that mentions a copyleft license fails the
  # audit twice: it is unaccounted for, and its words ask for review.
  def test_a_file_no_component_owns_that_names_a_copyleft_license_says_that_no_component_owns_it
    write("stray.txt", "Licensed under the GNU General Public License.\n")

    assert_includes audit.violations.map(&:to_s),
      "copyleft-text: stray.txt: names \"GNU General Public License\", but no component owns it; review it in inputs/licenses.yml"
  end

  def test_a_file_a_component_owns_that_names_a_copyleft_license_says_which_component_and_its_license
    write("lib/ruby/4.1.0+5/borrowed.rb", "# Licensed under the GNU General Public License, version 3.\n")

    assert_includes audit.violations.map(&:to_s),
      "copyleft-text: lib/ruby/4.1.0+5/borrowed.rb: names \"GNU General Public License\", but ruby is Ruby OR BSD-2-Clause; review it in inputs/licenses.yml"
  end

  # The audit reads the words of a file up to a limit, which a file of
  # words that large, such as a data file, is over.
  def test_the_audit_reads_no_file_over_the_limit_for_copyleft_words
    words = "GNU General Public License\n"
    write("lib/ruby/gems/4.1.0+5/gems/csv-3.3.5/small.txt", words)
    write("lib/ruby/gems/4.1.0+5/gems/csv-3.3.5/large.txt", words + ("x" * LicenseAudit::TEXT_LIMIT))

    assert_includes rules(audit), ["copyleft-text", "lib/ruby/gems/4.1.0+5/gems/csv-3.3.5/small.txt"]
    refute_includes rules(audit), ["copyleft-text", "lib/ruby/gems/4.1.0+5/gems/csv-3.3.5/large.txt"]
  end

  # A license's name wraps at the end of a line, and each line after the
  # break starts with its language's comment leader, as win32ole.c's
  # "GNU General Public" and " *  License" do.
  def test_a_license_name_that_wraps_across_lines_is_found
    {
      "c.c" => " *  You may distribute under the terms of either the GNU General Public\n *  License or the Artistic License.\n",
      "shell.sh" => "# Licensed under the GNU Lesser General\n# Public License.\n",
      "go.go" => "// the Eclipse Public\n// License\n",
      "lisp.el" => ";; the Mozilla\n;; Public License\n",
      "block.c" => "/* the Common Development and\n   Distribution License */\n",
      "bare.txt" => "the European Union Public\nLicense\n",
      "dos.txt" => "the GNU General Public\r\nLicense\r\n",
    }.each { |name, text| write("lib/ruby/4.1.0+5/#{name}", text) }

    found = rules(audit)

    %w[c.c shell.sh go.go lisp.el block.c bare.txt dos.txt].each do |name|
      assert_includes found, ["copyleft-text", "lib/ruby/4.1.0+5/#{name}"]
    end
  end

  # A blank line ends a sentence, so words either side of one aren't a
  # name.
  def test_words_either_side_of_a_blank_line_are_not_a_license_name
    write("lib/ruby/4.1.0+5/apart.txt", "see the GNU General Public\n\nLicense of another thing\n")

    refute_includes rules(audit), ["copyleft-text", "lib/ruby/4.1.0+5/apart.txt"]
  end

  # A cached gem's folders hold no words, so the audit reads only the
  # files in them.
  def test_a_cached_gem_with_folders_is_read_by_its_files
    write_cached_gem("csv", "3.3.5", "lib/" => nil, "lib/csv.rb" => "class CSV; end\n", "lib/borrowed.rb" => "# GNU General Public License\n")
    names = []

    assert LicenseAudit::CopyleftText.gem_files(File.join(@tree, "lib/ruby/gems/4.1.0+5/cache/csv-3.3.5.gem")) { |name, _bytes| names << name }
    assert_equal %w[lib/csv.rb lib/borrowed.rb], names
    assert_includes rules(audit), ["copyleft-text", "lib/ruby/gems/4.1.0+5/cache/csv-3.3.5.gem!lib/borrowed.rb"]
  end

  # A computer without Git can't tell the commit, and the error says so,
  # naming the command that couldn't run.
  def test_the_origin_says_when_git_cannot_run
    Dir.mktmpdir do |directory|
      git = File.join(directory, "no-such-git")
      error = assert_raises(RuntimeError) { LicenseAudit::Origin.of(env: {}, root: directory, git:) }

      assert_match(/\Acan't tell which commit of Outfit's builds builds: .*#{Regexp.escape(git)}.*, and OUTFIT_COMMIT is not set\z/, error.message)
    end
  end
end
