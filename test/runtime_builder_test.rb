# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/ca_bundles"
require_relative "support/ruby_source_pin"
require_relative "../tasks/runtime_builder"

# The parts of rake runtime that need no compiler: the pins it reads, the
# pruning it does, and the license audit it runs before it archives. CI's legs build real
# runtimes, and test/integration/built_app_test.rb runs them.
class RuntimeBuilderTest < Minitest::Test
  LEAKED = { "RUBYOPT" => "-rbundler/setup", "BUNDLE_GEMFILE" => "/nowhere/Gemfile", "RUBYLIB" => "/nowhere/lib" }.freeze

  def builder(name)
    RuntimeBuilder.new(platform: Fledge::Platform.find(name))
  end

  # bundle exec rake runtime sets RUBYOPT=-rbundler/setup, which the
  # miniruby of a cross build on the build machine cannot load without
  # rbconfig; the steps run as they do under ruby tasks/runtime_builder.rb.
  def test_a_step_runs_without_the_bundler_variables_of_the_rake_that_started_it
    seen = with_env(LEAKED) do
      Dir.mktmpdir do |dir|
        out = File.join(dir, "seen")
        builder("x86_64-linux").run("env", out:)
        File.read(out)
      end
    end

    assert_match(/^PATH=/i, seen)
    assert_empty(seen.lines.grep(/\A(#{LEAKED.keys.join('|')})=/))
  end

  def test_a_captured_step_runs_without_the_bundler_variables_of_the_rake_that_started_it
    seen = with_env(LEAKED) { builder("x86_64-linux").capture("env") }

    assert_match(/^PATH=/i, seen)
    assert_empty(seen.lines.grep(/\A(#{LEAKED.keys.join('|')})=/))
  end

  def with_env(variables)
    saved = ENV.to_h.slice(*variables.keys)
    ENV.update(variables)
    yield
  ensure
    variables.each_key { |name| saved.key?(name) ? ENV[name] = saved[name] : ENV.delete(name) }
  end

  # Every desktop builds its Ruby from source, so its pin names no
  # archive and says so by its build key, so that the license audit asks
  # for what that build holds; musl Linux's Ruby has pins of its own.
  def test_every_platform_builds_its_ruby_from_source
    pins = builder("x86_64-linux").sources.fetch("ruby").fetch("platforms")

    assert_equal Fledge::Platform.names.reject { |name| name.end_with?("-musl") }.sort, pins.keys.sort
    pins.each { |name, pin| assert_equal({ "build" => "fledge" }, pin, name) }
  end

  # musl Linux builds its Ruby from source, from pins of its
  # own: Ruby's source, and what its extensions link statically. Ruby's
  # source is a snapshot of Ruby's master, kept as a pre-release named
  # for its day and revision, whose revision the license audit looks
  # for in the runtime's programs (runtime/licenses.yml, ruby).
  def test_musl_pins_the_sources_its_ruby_builds_from
    pins = builder("x86_64-linux").sources.fetch("musl-ruby")
    ruby = YAML.safe_load_file(LicenseAudit::MAP).fetch("components").find { |entry| entry.fetch("id") == "ruby" }
    revision = ruby.fetch("embedded").first.fetch("evidence")

    assert_equal %w[ca-certificates libffi libyaml openssl ruby zlib], pins.keys.sort
    pins.each_value do |pin|
      assert_match(%r{\Ahttps://}, pin.fetch("url"))
      assert_match(/\A\h{64}\z/, pin.fetch("sha256"))
    end
    assert_equal "4.1.0-dev", pins.dig("ruby", "version")
    assert_match(%r{\Ahttps://github\.com/setdef/Fledge/releases/download/inputs-ruby-master-\d{8}-#{revision}/snapshot-master\.tar\.gz\z},
      pins.dig("ruby", "url"))
    assert_equal pins.dig("ruby", "url"), ruby.fetch("download")
    assert_equal "4.1.0dev (master #{revision})", ruby.fetch("version")
  end

  # The Ruby that Fledge's own archives for macOS, glibc Linux, and
  # Windows are built from is the snapshot musl Linux is built from, so
  # one revision of Ruby's source is in every runtime.
  def test_macos_and_glibc_linux_build_the_snapshot_musl_linux_builds
    sources = builder("x86_64-linux").sources

    assert_equal sources.dig("musl-ruby", "ruby"), sources.dig("ruby-build", "ruby")
  end

  # llvm-mingw is pinned for each platform that builds the Windows
  # runtime, on Windows itself, and for each that reads a runtime's
  # compiled files with its tools.
  def test_llvm_mingw_is_pinned_for_every_platform_that_builds_the_windows_runtime
    pin = builder("x64-mingw-ucrt").sources.fetch("llvm-mingw")

    assert_equal %w[aarch64-linux aarch64-mingw-ucrt arm64-darwin x64-mingw-ucrt x86_64-linux], pin.fetch("hosts").keys.sort
    pin.fetch("hosts").each_value do |host|
      assert_match(%r{\Ahttps://github\.com/mstorsjo/llvm-mingw/releases/download/#{pin.fetch('version')}/llvm-mingw-#{pin.fetch('version')}-ucrt-}, host.fetch("url"))
      assert_match(/\A\h{64}\z/, host.fetch("sha256"))
    end
  end

  def test_libxcrypt_is_pinned_by_sha256
    pin = builder("x86_64-linux").sources.fetch("libxcrypt")

    assert_match(/\A\h{64}\z/, pin.fetch("sha256"))
    assert_match(%r{\Ahttps://}, pin.fetch("url"))
  end

  # libxcrypt 4.5.2 turns its warnings into errors, and GCC 15's C23
  # default with glibc 2.43's const-preserving strchr warns in
  # crypt-sm3-yescrypt.c and crypt-gost-yescrypt.c, so the build keeps
  # warnings as warnings, with rv-ruby's options otherwise.
  def test_libxcrypt_builds_with_rv_rubys_options_and_warnings_left_as_warnings
    Dir.mktmpdir do |dir|
      commands = Pinned.new(builder("x86_64-linux").sources)
      RuntimeBuilder::Linux.build_libxcrypt(commands, dir)

      configure = commands.ran.find { |command| command.first == "./configure" }
      expected = %w[
        --enable-shared
        --disable-static
        --disable-obsolete-api
        --disable-xcrypt-compat-files
        --disable-failure-tokens
        --disable-valgrind
        --disable-werror
      ]
      assert_equal ["./configure", "--prefix=#{File.join(dir, 'libxcrypt-prefix')}", *expected], configure
    end
  end

  # A pin names mirrors only where RuntimeBuilder#fetch_pin reads it, so
  # that a mirror is tried: .github/scripts/fetch_pin.rb, which alone reads
  # the replaceability pins, and RuntimeBuilder::Msys2, which reads
  # MSYS2's base archive, its signature, and the keyring.
  def test_only_the_pins_fetch_pin_reads_name_mirrors_and_each_is_https
    mirrored = mirrored_pins(builder("x86_64-linux").sources)

    assert_equal [%w[msys2 base], %w[msys2 base signature], %w[msys2 keyring], %w[replaceability musl]],
      mirrored.keys.sort
    mirrored.each_value do |urls|
      refute_empty urls
      urls.each { |url| assert_match(%r{\Ahttps://}, url) }
    end
  end

  def mirrored_pins(node, path = [])
    return {} unless node.is_a?(Hash)

    own = node.key?("mirrors") ? { path => node.fetch("mirrors") } : {}
    node.except("mirrors").reduce(own) { |found, (key, child)| found.merge(mirrored_pins(child, path + [key])) }
  end

  # A release publishes these beside each runtime, and fledge build
  # downloads the first by the name Fledge::Runtimes gives it.
  def test_the_assets_are_named_for_the_version_and_platform
    assert_equal({
      runtime: "fledge-runtime-1.2.3-x86_64-linux.tar.gz",
      sbom: "fledge-runtime-1.2.3-x86_64-linux.spdx.json",
      notices: "fledge-runtime-1.2.3-x86_64-linux-NOTICES.txt",
      sources: "fledge-runtime-1.2.3-x86_64-linux-lgpl-sources.tar.gz",
    }, builder("x86_64-linux").assets(version: "1.2.3"))
    assert_equal Fledge::Runtimes.file_name(Fledge::Platform.find("x64-mingw-ucrt")), builder("x64-mingw-ucrt").assets.fetch(:runtime)
  end

  # ADR 108: a Linux or Windows platform's copyleft runtime is built
  # whole, in a folder of its own, and published beside the default
  # runtime under names of its own, which Fledge::Runtimes downloads.
  def test_a_copyleft_runtime_is_built_apart_and_named_for_its_platform_and_marked_copyleft
    linux = Fledge::Platform.find("x86_64-linux")
    copyleft = RuntimeBuilder.new(platform: linux, copyleft: true)
    default = builder("x86_64-linux")

    assert_equal({
      runtime: "fledge-runtime-1.2.3-x86_64-linux-copyleft.tar.gz",
      sbom: "fledge-runtime-1.2.3-x86_64-linux-copyleft.spdx.json",
      notices: "fledge-runtime-1.2.3-x86_64-linux-copyleft-NOTICES.txt",
      sources: "fledge-runtime-1.2.3-x86_64-linux-copyleft-lgpl-sources.tar.gz",
    }, copyleft.assets(version: "1.2.3"))
    assert_equal Fledge::Runtimes.file_name(linux, copyleft: true), File.basename(copyleft.archive_path)
    assert_equal ["fledge-runtime-x86_64-linux-copyleft", "fledge-runtime-x86_64-linux"], [copyleft.top, default.top]
    assert_equal "#{default.build_dir}-copyleft", copyleft.build_dir
    refute_equal default.key_path, copyleft.key_path
    windows = RuntimeBuilder.new(platform: Fledge::Platform.find("aarch64-mingw-ucrt"), copyleft: true)
    assert_equal "fledge-runtime-1.2.3-aarch64-mingw-ucrt-copyleft.tar.gz", windows.assets(version: "1.2.3").fetch(:runtime)
  end

  # Only the platforms of Linux and Windows have a copyleft runtime.
  def test_a_platform_with_no_copyleft_runtime_has_none_to_build
    [Fledge::Platform.find("arm64-darwin"), RuntimeBuilder.platform("ios")].each do |platform|
      error = assert_raises(Fledge::UsageError) { RuntimeBuilder.new(platform:, copyleft: true) }
      assert_equal "#{platform} has no copyleft runtime: only the platforms of linux and windows have one", error.message
    end
  end

  # rake "runtime[PLATFORM,copyleft]" and ruby tasks/runtime_builder.rb
  # PLATFORM copyleft build the copyleft runtime, and nothing after the
  # platform its default one.
  def test_the_word_after_the_platform_chooses_the_copyleft_runtime
    assert_equal [true, false], [RuntimeBuilder.copyleft?("copyleft"), RuntimeBuilder.copyleft?(nil)]
    error = assert_raises(Fledge::UsageError) { RuntimeBuilder.copyleft?("gpl") }
    assert_equal "gpl is not a kind of runtime: write copyleft for the platform's copyleft runtime, or nothing for its default runtime", error.message
  end

  # Linux, musl Linux too, ships an LGPL library, and Windows NSIS, whose
  # license asks for its source, so their releases carry the source; macOS
  # ships neither. The mobile runtimes carry three each
  # (test/mobile_runtime_test.rb).
  def test_a_release_publishes_every_platforms_assets_and_the_lgpl_sources_where_they_ship
    assets = RuntimeBuilder.release_assets(version: "1.2.3")

    assert_equal 41, assets.size
    assert_equal assets.sort, assets
    Fledge::Platform.names.each { |name| refute_includes assets, "fledge-runtime-1.2.3-#{name}-dev.tar.gz" }
    assert_includes assets, "fledge-runtime-1.2.3-x64-mingw-ucrt-lgpl-sources.tar.gz"
    assert_includes assets, "fledge-runtime-1.2.3-aarch64-mingw-ucrt-lgpl-sources.tar.gz"
    assert_includes assets, "fledge-runtime-1.2.3-aarch64-linux-lgpl-sources.tar.gz"
    assert_includes assets, "fledge-runtime-1.2.3-x86_64-linux-musl-lgpl-sources.tar.gz"
    refute_includes assets, "fledge-runtime-1.2.3-arm64-darwin-lgpl-sources.tar.gz"
    assert_includes assets, "fledge-runtime-1.2.3-arm64-darwin.spdx.json"
    %w[x86_64-linux aarch64-linux].each do |name|
      assert_includes assets, "fledge-runtime-1.2.3-#{name}-copyleft.tar.gz"
      assert_includes assets, "fledge-runtime-1.2.3-#{name}-copyleft-lgpl-sources.tar.gz"
    end
    refute_includes assets, "fledge-runtime-1.2.3-x86_64-linux-musl-copyleft.tar.gz"
    refute_includes assets, "fledge-runtime-1.2.3-x64-mingw-ucrt-copyleft.tar.gz"
  end

  # ADR 108's copyleft runtime of each glibc Linux platform is published
  # beside its default runtime. musl Linux's and Windows' are not: their
  # builds compile Ruby again, which CI may not do for a runtime whose
  # Ruby is the default's (#270).
  def test_a_release_publishes_a_glibc_linux_platforms_copyleft_runtime_beside_its_default
    linux = RuntimeBuilder.released("aarch64-linux")

    assert_equal [["aarch64-linux", false], ["aarch64-linux", true]], linux.map { |each| [each.platform.name, each.copyleft?] }
    %w[x86_64-linux-musl x64-mingw-ucrt arm64-darwin ios].each do |name|
      assert_equal [[name, false]], RuntimeBuilder.released(name).map { |each| [each.platform.name, each.copyleft?] }
    end
  end

  def files(root)
    Dir.glob("**/*", base: root).select { |path| File.file?(File.join(root, path)) }.sort
  end

  # A small Linux runtime made of real (small) ELF files, shaped like
  # the one the Linux recipe stages, which a tool here must read.
  def linux_stage(root)
    TestReaders.need(self, :elf)
    rust = LicenseEvidence.of("rust-std-fledge")
    {
      "launcher" => Binaries.elf(needed: %w[libcrypt.so.2 libc.so.6], payload: "#{RubySourcePin.revision} #{rust} GCC: ("),
      "bin/ruby" => Binaries.elf(needed: %w[libcrypt.so.2 libc.so.6], payload: "#{RubySourcePin.revision} #{rust} GCC: ( ruby: could not run "),
      "lib/libcrypt.so.2" => Binaries.elf(needed: %w[libc.so.6], payload: "XCRYPT_4.4\0yescrypt-ROMhash"),
      "lib/ruby/4.0.0/set.rb" => "class Set; end\n",
      "libexec/cert.pem" => CaBundles.curl,
    }.each do |path, bytes|
      FileUtils.mkdir_p(File.dirname(File.join(root, path)))
      File.binwrite(File.join(root, path), bytes)
    end
    root
  end

  def test_license_writes_the_notices_and_sbom_of_a_runtime_that_meets_the_policy
    Dir.mktmpdir do |stage|
      report = nil
      out, = capture_io { report = builder("x86_64-linux").license(linux_stage(stage)) }

      assert_equal "x86_64-linux: 5 files in 6 components meet the license policy\n", out
      assert_empty report.violations
      assert_equal %w[NOTICES.txt sbom.spdx.json], Dir.children(File.join(stage, "notices")).sort
      notices = File.read(File.join(stage, "notices/NOTICES.txt"))
      libxcrypt = YAML.safe_load_file(File.expand_path("../runtime/sources.yml", __dir__)).dig("libxcrypt", "version")
      assert_includes notices, "libxcrypt, which backs String#crypt\n  Version: #{libxcrypt}\n  License: LGPL-2.1-or-later"
      assert_includes notices, "fledge-runtime-VERSION-x86_64-linux-lgpl-sources.tar.gz"
      assert_includes notices, "=== libxcrypt/COPYING.LIB"
      sbom = JSON.parse(File.read(File.join(stage, "notices/sbom.spdx.json")))
      commit = LicenseAudit.commit
      assert_includes notices, "https://github.com/setdef/Fledge/tree/#{commit}"
      assert_equal "fledge-runtime-x86_64-linux", sbom.fetch("name")
      assert_equal ["Tool: fledge-license-audit-#{commit}"], sbom.dig("creationInfo", "creators")
      refute_includes [notices, JSON.generate(sbom)].join, Fledge::VERSION
      assert_equal %w[./bin/ruby ./launcher ./lib/libcrypt.so.2 ./lib/ruby/4.0.0/set.rb ./libexec/cert.pem],
        sbom.fetch("files").map { |file| file.fetch("fileName") }
    end
  end

  # A copyleft runtime's notices send its recipient to its own source
  # bundle, and its SBOM names it, not the default runtime beside it.
  def test_license_names_the_copyleft_runtime_in_its_notices_and_sbom
    Dir.mktmpdir do |stage|
      copyleft = RuntimeBuilder.new(platform: Fledge::Platform.find("x86_64-linux"), copyleft: true)
      capture_io { copyleft.license(linux_stage(stage)) }

      notices = File.read(File.join(stage, "notices/NOTICES.txt"))
      assert_includes notices, "fledge-runtime-VERSION-x86_64-linux-copyleft-lgpl-sources.tar.gz"
      refute_includes notices, "fledge-runtime-VERSION-x86_64-linux-lgpl-sources.tar.gz"
      assert_equal "fledge-runtime-x86_64-linux-copyleft", JSON.parse(File.read(File.join(stage, "notices/sbom.spdx.json"))).fetch("name")
    end
  end

  # The build's gate: a runtime that breaks the policy is never archived.
  def test_license_refuses_a_runtime_with_libxcrypt_linked_into_bin_ruby_or_a_gpl_gem
    Dir.mktmpdir do |stage|
      linux_stage(stage)
      File.binwrite(File.join(stage, "bin/ruby"), Binaries.elf(needed: %w[libc.so.6], payload: "#{RubySourcePin.revision} /rustc/4eb161250e340c8f48f66e2b929ef4a5bed7c181/ GCC: ( yescrypt-ROMhash"))
      gems = File.join(stage, "lib/ruby/gems/4.0.0")
      write_spec(gems, "copyleft", "1.0.0", licenses: ["GPL-3.0-only"])
      FileUtils.mkdir_p(File.join(gems, "gems/copyleft-1.0.0"))
      File.write(File.join(gems, "gems/copyleft-1.0.0/copyleft.rb"), "")

      error = assert_raises(LicenseAudit::Failure) { builder("x86_64-linux").license(stage) }
      assert_includes error.message, "static-copyleft: bin/ruby: holds libxcrypt's code"
      assert_includes error.message, "gem-copyleft-1.0.0 is GPL-3.0-only, which the policy does not allow"
      refute_path_exists File.join(stage, "notices")
    end
  end

  # nkf's ext/java goes from the installed gem and from its .gem, which
  # RubyGems still verifies and installs.
  def test_prune_jruby_removes_nkfs_java_sources_from_the_gem_and_its_cache
    Dir.mktmpdir do |gems|
      files = { "lib/nkf.rb" => "module NKF; end\n", "ext/nkf/nkf.c" => "/* nkf */\n", "ext/java/org/jruby/ext/nkf/RubyNKF.java" => "/* EPL 2.0/LGPL 2.1 */\n" }
      files.each do |name, content|
        FileUtils.mkdir_p(File.dirname(File.join(gems, "gems/nkf-0.2.0", name)))
        File.write(File.join(gems, "gems/nkf-0.2.0", name), content)
      end
      spec = Gem::Specification.new do |gem|
        gem.name = "nkf"
        gem.version = "0.2.0"
        gem.summary = "nkf"
        gem.authors = ["x"]
        gem.files = files.keys
      end
      FileUtils.mkdir_p(File.join(gems, "cache"))
      cache = File.join(gems, "cache/nkf-0.2.0.gem")
      capture_io { Dir.chdir(File.join(gems, "gems/nkf-0.2.0")) { Gem::Package.build(spec, true, false, cache) } }

      RuntimeBuilder::Pruning.prune_jruby(gems)

      refute_path_exists File.join(gems, "gems/nkf-0.2.0/ext/java")
      assert_path_exists File.join(gems, "gems/nkf-0.2.0/ext/nkf/nkf.c")
      package = Gem::Package.new(File.join(gems, "cache/nkf-0.2.0.gem"))
      package.verify
      assert_equal %w[ext/nkf/nkf.c lib/nkf.rb], package.contents.sort
      assert_equal %w[ext/nkf/nkf.c lib/nkf.rb], package.spec.files.sort
      package.extract_files(File.join(gems, "pristine"))
      assert_equal "module NKF; end\n", File.read(File.join(gems, "pristine/lib/nkf.rb"))
    end
  end

  def make_files(root, files)
    files.each do |file|
      FileUtils.mkdir_p(File.dirname(File.join(root, file)))
      FileUtils.touch(File.join(root, file))
    end
  end

  def write_spec(gems, name, version, default: false, executables: [], licenses: [])
    folder = File.join(gems, "specifications", *("default" if default))
    FileUtils.mkdir_p(folder)
    spec = Gem::Specification.new do |s|
      s.name = name
      s.version = version
      s.summary = name
      s.authors = ["x"]
      s.executables = executables
      s.licenses = licenses
    end
    File.write(File.join(folder, "#{name}-#{version}.gemspec"), spec.to_ruby)
  end

  def kept(root)
    Dir.glob("**/*", base: root).select { |path| File.file?(File.join(root, path)) }.sort
  end

  # Everything a standard Ruby installs and Ruby code can reach stays;
  # what only compilers, debuggers, and documentation tools read goes,
  # and so do gems no standard Ruby 4.1 installs, such as bootsnap.
  def test_prune_keeps_default_and_bundled_gems_and_drops_what_no_ruby_code_reads
    Dir.mktmpdir do |ruby|
      gems = File.join(ruby, "gems/4.0.0")
      make_files(ruby, %w[
        4.0.0/json.rb
        4.0.0/arm64-darwin23/json/ext/parser.bundle
        4.0.0/arm64-darwin23/json/ext/parser.bundle.dSYM/Contents/Info.plist
        4.0.0/arm64-darwin23/stray.a
        include/ruby.h
        pkgconfig/ruby-4.0.pc
        gems/4.0.0/gems/bundler-4.0.20/exe/bundle
        gems/4.0.0/gems/csv-3.3.5/lib/csv.rb
        gems/4.0.0/gems/bigdecimal-4.0.1/lib/bigdecimal.rb
        gems/4.0.0/gems/bigdecimal-4.0.1/ext/bigdecimal/bigdecimal.h
        gems/4.0.0/gems/bootsnap-1.24.6/lib/bootsnap.rb
        gems/4.0.0/cache/csv-3.3.5.gem
        gems/4.0.0/cache/bootsnap-1.24.6.gem
        gems/4.0.0/build_info/csv-3.3.5.info
        gems/4.0.0/build_info/bootsnap-1.24.6.info
        gems/4.0.0/extensions/arm64-darwin-23/4.0.0-static/bigdecimal-4.0.1/bigdecimal.bundle
        gems/4.0.0/extensions/arm64-darwin-23/4.0.0-static/bootsnap-1.24.6/bootsnap.bundle
        gems/4.0.0/doc/csv-3.3.5/ri/x
        gems/4.0.0/plugins/rdoc_plugin.rb
      ])
      write_spec(gems, "json", "2.18.0", default: true)
      write_spec(gems, "bundler", "4.0.20", default: true, executables: %w[bundle bundler])
      write_spec(gems, "csv", "3.3.5")
      write_spec(gems, "bigdecimal", "4.0.1")
      write_spec(gems, "bootsnap", "1.24.6", executables: %w[bootsnap])

      removed = RuntimeBuilder::Pruning.prune(ruby, %w[csv bigdecimal])

      assert_equal %w[bootsnap], removed
      assert_equal %w[
        4.0.0/arm64-darwin23/json/ext/parser.bundle
        4.0.0/json.rb
        gems/4.0.0/build_info/csv-3.3.5.info
        gems/4.0.0/cache/csv-3.3.5.gem
        gems/4.0.0/extensions/arm64-darwin-23/4.0.0-static/bigdecimal-4.0.1/bigdecimal.bundle
        gems/4.0.0/gems/bigdecimal-4.0.1/lib/bigdecimal.rb
        gems/4.0.0/gems/bundler-4.0.20/exe/bundle
        gems/4.0.0/gems/csv-3.3.5/lib/csv.rb
        gems/4.0.0/plugins/rdoc_plugin.rb
        gems/4.0.0/specifications/bigdecimal-4.0.1.gemspec
        gems/4.0.0/specifications/csv-3.3.5.gemspec
        gems/4.0.0/specifications/default/bundler-4.0.20.gemspec
        gems/4.0.0/specifications/default/json-2.18.0.gemspec
      ], kept(ruby)
    end
  end

  # mkmf links the test program of every have_func and have_library
  # against the static libruby in $(libdir), so a runtime keeps it beside
  # lib/ruby, stripped of the debug sections a link never reads;
  # libxcrypt's static library and crypt.h stay out, and so do zlib's,
  # whose shared library every Linux provides. OpenSSL's and libyaml's
  # headers, static libraries, and pkg-config files come, from the prefix
  # the Ruby's libraries were built into, so that a gem fledge build
  # compiles links the OpenSSL the runtime's Ruby has.
  def test_a_unix_runtime_keeps_the_static_libruby_and_the_libraries_gems_compile_against
    Dir.mktmpdir do |dir|
      prefix = File.join(dir, "prefix")
      make_files(prefix, %w[
        bin/ruby
        bin/gem
        include/ruby-4.1.0+5/ruby.h
        include/crypt.h
        include/openssl/ssl.h
        include/yaml.h
        include/zlib.h
        lib/libruby.4.1-static.a
        lib/libcrypt.a
        lib/libssl.a
        lib/libcrypto.a
        lib/libyaml.a
        lib/libz.a
        lib/pkgconfig/ruby-4.1.pc
        lib/pkgconfig/libcrypt.pc
        lib/pkgconfig/zlib.pc
        lib/ruby/4.1.0+5/rubygems.rb
        libexec/cert.pem
      ])
      %w[openssl libssl libcrypto yaml-0.1].each do |name|
        File.write(File.join(prefix, "lib/pkgconfig/#{name}.pc"), "prefix=${pcfiledir}/../..\nlibdir=${prefix}/lib\n")
      end
      FileUtils.mkdir_p(File.join(prefix, "lib/ruby/gems/4.1.0+5/specifications"))
      commands = Recording.new(platform: Fledge::Platform.find("x86_64-linux"))
      recipe = RuntimeBuilder::Linux.new(builder: commands, build_dir: dir)
      recipe.instance_variable_set(:@prefix, prefix)
      recipe.instance_variable_set(:@built, Struct.new(:deps, :bundled_gems).new(prefix, []))
      stage = File.join(dir, "stage")

      recipe.__send__(:copy_ruby, stage)

      assert_equal %w[lib/libcrypto.a lib/libruby.4.1-static.a lib/libssl.a lib/libyaml.a], kept(stage).grep(/\.a\z/).sort
      assert_equal %w[lib/pkgconfig/libcrypto.pc lib/pkgconfig/libssl.pc lib/pkgconfig/openssl.pc lib/pkgconfig/yaml-0.1.pc],
        kept(stage).grep(%r{\Alib/pkgconfig/}).sort
      assert_equal %w[include/openssl/ssl.h include/ruby-4.1.0+5/ruby.h include/yaml.h], kept(stage).grep(%r{\Ainclude/}).sort
      assert_equal [["strip", "-S", File.join(stage, "lib/libruby.4.1-static.a")]], commands.ran
    end
  end

  # A builder for +name+, whose runtime builds Ruby from source.
  def from_source(name, dir)
    sources = YAML.safe_load_file(File.join(RuntimeBuilder::ROOT, "runtime", "sources.yml"))
    sources.dig("ruby", "platforms")[name] = { "build" => "fledge" }
    File.write(File.join(dir, "sources.yml"), YAML.dump(sources))
    RuntimeBuilder.new(platform: Fledge::Platform.find(name), sources: File.join(dir, "sources.yml"), rubies: File.join(dir, "rubies")).tap do |builder|
      # Asking the computer's compilers for their versions (Key.toolchain)
      # would make each key a process or two slower.
      builder.define_singleton_method(:toolchain) { { "cc --version" => "cc 14" } }
    end
  end

  # Stands in for Fledge's own Ruby, built from source in the runtime's
  # build folder (RubyArchive): #ruby leaves a prefix and the libraries'
  # prefix there, and counts how often it built them.
  class Built
    attr_reader :build_dir, :builds

    def initialize(build_dir)
      @build_dir = build_dir
      @builds = 0
    end

    def prefix = File.join(build_dir, "ruby", "4.1.0")
    def deps = File.join(build_dir, "deps")
    def bundled_gems = %w[rake debug]
    def outputs = %w[ruby deps]

    def ruby
      @builds += 1
      [prefix, deps].each { |folder| FileUtils.mkdir_p(folder) }
      File.write(File.join(prefix, "ruby"), "built")
      prefix
    end
  end

  # A runtime builds its Ruby from source in its own build, as Fledge's
  # Ruby archive is built,
  # and the runtime then keeps what that source bundles and the libraries
  # its extensions were built with, for gems to compile against.
  def test_a_unix_runtime_builds_its_ruby_from_source
    Dir.mktmpdir do |dir|
      builder = from_source("x86_64-linux", dir)
      built = Built.new(File.join(dir, "built"))
      recipe = RuntimeBuilder::Linux.new(builder:, build_dir: File.join(dir, "build"))
      archive = recipe.__send__(:ruby_archive)
      recipe.define_singleton_method(:ruby_archive) { built }

      prefix = capture_subprocess_io { recipe.__send__(:unpack_ruby) } && built.prefix

      assert_equal builder.sources.dig("ruby-build", "ruby"), archive.pins.fetch("ruby")
      assert_equal File.join(dir, "build", "ruby-build", "x86_64-linux", "deps"), archive.deps
      assert_equal 1, built.builds
      assert_equal "built", File.read(File.join(prefix, "ruby"))
      assert_equal built.deps, recipe.__send__(:gem_libraries)
      assert_equal %w[rake debug], recipe.__send__(:bundled_gems)
    end
  end

  # A runtime whose Ruby has the inputs an earlier build's had unpacks the
  # Ruby that build kept, and compiles none, however much else of the
  # runtime changed; another Ruby is compiled, and kept beside it.
  def test_a_unix_runtime_reuses_the_ruby_an_earlier_build_compiled_from_the_same_inputs
    Dir.mktmpdir do |dir|
      builder = from_source("x86_64-linux", dir)
      compile = lambda do |into|
        Built.new(File.join(dir, into)).tap do |built|
          recipe = RuntimeBuilder::Linux.new(builder:, build_dir: File.join(dir, "build"))
          recipe.define_singleton_method(:ruby_archive) { built }
          capture_subprocess_io { recipe.__send__(:unpack_ruby) }
        end
      end
      first = compile.call("first")
      again = compile.call("again")

      assert_equal [1, 0], [first.builds, again.builds]
      assert_equal "built", File.read(File.join(again.prefix, "ruby"))
      builder.sources.dig("ruby-build", "ruby")["sha256"] = "0" * 64

      assert_equal 1, compile.call("moved").builds
      assert_equal 2, Dir.children(File.join(dir, "rubies")).grep(/\.tar\.gz\z/).size
    end
  end

  # Fledge's own build of OpenSSL and libyaml writes its folder into
  # their pkg-config files, which must name the runtime's own folder
  # wherever the runtime is unpacked, as jdx/ruby's do.
  def test_a_gem_librarys_pkg_config_file_names_the_folder_it_is_in
    Dir.mktmpdir do |dir|
      deps = File.join(dir, "deps")
      make_files(deps, %w[include/yaml.h lib/libyaml.a])
      FileUtils.mkdir_p(File.join(deps, "lib/pkgconfig"))
      File.write(File.join(deps, "lib/pkgconfig/yaml-0.1.pc"), "prefix=#{deps}\nlibdir=#{deps}/lib\nincludedir=${prefix}/include\n")
      stage = File.join(dir, "stage")

      RuntimeBuilder::Unix.copy_gem_libraries(deps, stage)

      assert_equal "prefix=${pcfiledir}/../..\nlibdir=${pcfiledir}/../../lib\nincludedir=${prefix}/include\n",
        File.read(File.join(stage, "lib/pkgconfig/yaml-0.1.pc"))
    end
  end

  # A build whose programs spell a path another way than Ruby does (MSYS2
  # writes C:/work/deps as /c/work/deps) leaves that spelling in the files,
  # and the runtime's copy names the folder it is in all the same.
  def test_a_gem_librarys_pkg_config_file_names_the_folder_it_is_in_whatever_the_builds_spelling
    Dir.mktmpdir do |dir|
      deps = File.join(dir, "deps")
      make_files(deps, %w[include/openssl/ssl.h lib/libssl.a])
      FileUtils.mkdir_p(File.join(deps, "lib/pkgconfig"))
      File.write(File.join(deps, "lib/pkgconfig/libssl.pc"), "prefix=/c/work/deps\nlibdir=/c/work/deps/lib\nincludedir=${prefix}/include\n")
      stage = File.join(dir, "stage")

      RuntimeBuilder::Recipe.copy_gem_libraries(deps, stage, named: "/c/work/deps")

      assert_equal "prefix=${pcfiledir}/../..\nlibdir=${pcfiledir}/../../lib\nincludedir=${prefix}/include\n",
        File.read(File.join(stage, "lib/pkgconfig/libssl.pc"))
      assert_path_exists File.join(stage, "include/openssl/ssl.h")
    end
  end

  # A builder that keeps the commands a recipe runs instead of running
  # them, and is otherwise the real one.
  class Recording < RuntimeBuilder
    def ran
      @ran ||= []
    end

    def run(*command, **)
      ran << command
    end
  end

  def test_prune_bin_drops_the_executables_of_removed_gems_only
    Dir.mktmpdir do |bin|
      make_files(bin, %w[ruby gem bundle rake bootsnap])

      RuntimeBuilder::Pruning.prune_bin(bin, %w[bootsnap])

      assert_equal %w[bundle gem rake ruby], kept(bin)
    end
  end

  # A Windows Ruby's tree keeps its shape; what goes is documentation,
  # static libraries and pkg-config files. The gems' wrappers stay, and
  # so does the import library of Ruby's DLL, which mkmf links against.
  def test_prune_windows_keeps_rubys_programs_dlls_wrappers_and_gems
    Dir.mktmpdir do |tree|
      make_files(tree, %w[
        LICENSE.txt
        bin/ruby.exe
        bin/rubyw.exe
        bin/x64-ucrt-ruby400.dll
        bin/ruby_builtin_dlls/libz-1.dll
        bin/bundle
        bin/bundle.bat
        bin/gem.cmd
        include/ruby-4.0.0/ruby.h
        lib/libx64-ucrt-ruby400.dll.a
        lib/libother-static.a
        lib/pkgconfig/ruby-4.0.pc
        lib/ruby/4.0.0/json.rb
        lib/ruby/4.0.0/x64-mingw-ucrt/zlib.so
        lib/ruby/4.0.0/etc/ssl/cert.pem
        lib/ruby/gems/4.0.0/gems/csv-3.3.5/lib/csv.rb
        lib/ruby/gems/4.0.0/extensions/x64-mingw-ucrt/4.0.0/fiddle-1.1.8/libffi-8.dll
        share/doc/ruby/README.md
        share/ri/4.0.0/system/String/cdesc-String.ri
      ])
      gems = File.join(tree, "lib/ruby/gems/4.0.0")
      write_spec(gems, "json", "2.18.0", default: true)
      write_spec(gems, "csv", "3.3.5")
      write_spec(gems, "fiddle", "1.1.8")

      RuntimeBuilder::Pruning.prune_windows(tree, %w[csv fiddle])

      assert_equal %w[
        LICENSE.txt
        bin/bundle
        bin/bundle.bat
        bin/gem.cmd
        bin/ruby.exe
        bin/ruby_builtin_dlls/libz-1.dll
        bin/rubyw.exe
        bin/x64-ucrt-ruby400.dll
        include/ruby-4.0.0/ruby.h
        lib/libx64-ucrt-ruby400.dll.a
        lib/ruby/4.0.0/etc/ssl/cert.pem
        lib/ruby/4.0.0/json.rb
        lib/ruby/4.0.0/x64-mingw-ucrt/zlib.so
        lib/ruby/gems/4.0.0/extensions/x64-mingw-ucrt/4.0.0/fiddle-1.1.8/libffi-8.dll
        lib/ruby/gems/4.0.0/gems/csv-3.3.5/lib/csv.rb
        lib/ruby/gems/4.0.0/specifications/csv-3.3.5.gemspec
        lib/ruby/gems/4.0.0/specifications/default/json-2.18.0.gemspec
        lib/ruby/gems/4.0.0/specifications/fiddle-1.1.8.gemspec
      ], kept(tree)
    end
  end

  def test_install_rubygems_defaults_replaces_a_hook_already_there_with_fledges
    Dir.mktmpdir do |ruby|
      defaults = File.join(ruby, "4.1.0+6/rubygems/defaults")
      FileUtils.mkdir_p(defaults)
      File.write(File.join(ruby, "4.1.0+6/rubygems.rb"), "module Gem; end\n")
      FileUtils.mkdir_p(File.join(ruby, "site_ruby/4.1.0+6"))
      File.write(File.join(defaults, "operating_system.rb"), "module Gem; end\n")

      builder("x64-mingw-ucrt").install_rubygems_defaults(ruby)

      assert_equal File.read(File.join(RuntimeBuilder::ROOT, "runtime/rubygems/operating_system.rb")),
        File.read(File.join(defaults, "operating_system.rb"))
    end
  end

  # Ruby's own tree names the folder of its library: MAJOR.MINOR.0 for a
  # release, with its ABI version for a preview or a snapshot of master.
  def test_ruby_abi_is_the_folder_that_holds_rubygems
    Dir.mktmpdir do |ruby|
      FileUtils.mkdir_p(File.join(ruby, "gems/4.1.0+5"))
      FileUtils.mkdir_p(File.join(ruby, "site_ruby/4.1.0+5"))
      error = assert_raises(RuntimeError) { RuntimeBuilder.ruby_abi(ruby) }
      assert_equal "#{ruby} holds no one Ruby standard library: ", error.message

      FileUtils.mkdir_p(File.join(ruby, "4.1.0+5"))
      File.write(File.join(ruby, "4.1.0+5/rubygems.rb"), "module Gem; end\n")
      assert_equal "4.1.0+5", RuntimeBuilder.ruby_abi(ruby)
    end
  end

  def test_the_extension_api_of_a_static_ruby_is_its_rbconfigs_ruby_version
    Dir.mktmpdir do |build|
      File.write(File.join(build, "rbconfig.rb"), %(  CONFIG["MAJOR"] = "4"\n  CONFIG["ruby_version"] = "4.1.0+5"\n))
      assert_equal "4.1.0+5-static", RuntimeBuilder::Mobile.extension_api(build)
      File.write(File.join(build, "rbconfig.rb"), %(  CONFIG["ENABLE_SHARED"] = "no"\n  CONFIG["ruby_version"] = "4.1.0+5"\n))
      assert_equal "4.1.0+5-static", RuntimeBuilder::Mobile.extension_api(build)
    end
  end

  # Android's Ruby is a shared library, whose gems' extension folders
  # RubyGems names for the Ruby's version alone, as a desktop's.
  def test_the_extension_api_of_a_shared_ruby_is_its_rbconfigs_ruby_version_alone
    Dir.mktmpdir do |build|
      File.write(File.join(build, "rbconfig.rb"), %(  CONFIG["ENABLE_SHARED"] = "yes"\n  CONFIG["ruby_version"] = "4.1.0+5"\n))
      assert_equal "4.1.0+5", RuntimeBuilder::Mobile.extension_api(build)
    end
  end

  def test_dearmor_decodes_ascii_armor_and_checks_its_crc
    armored = "-----BEGIN PGP ARMORED FILE-----\nComment: Use \"gpg --dearmor\" for unpacking\n\n" \
      "RmxlZGdl\n=jMjj\n-----END PGP ARMORED FILE-----\n"

    assert_equal "Fledge", RuntimeBuilder::Armor.dearmor(armored)
    assert_equal "Fledge", RuntimeBuilder::Armor.dearmor(armored.gsub("\n", "\r\n"))
    error = assert_raises(RuntimeError) { RuntimeBuilder::Armor.dearmor(armored.sub("RmxlZGdl", "RmxlZGdm")) }
    assert_equal "the armor's CRC-24 does not match its data", error.message
    assert_raises(RuntimeError) { RuntimeBuilder::Armor.dearmor("not armor") }
  end

  # The archive's file name carries the version of the release that
  # publishes it, and its top folder none, so that a later release
  # publishes the same archive under its own name.
  # A run takes a runtime that a run at another version built, and names
  # its files for its own version, leaving every other platform's alone.
  def test_a_runtime_built_at_another_version_is_named_for_this_one
    Dir.mktmpdir do |folder|
      old = builder("x86_64-linux").assets(version: "0.17.0").values
      musl = builder("x86_64-linux-musl").assets(version: "0.17.0").values
      (old + musl).each { |name| File.write(File.join(folder, name), name) }

      named = builder("x86_64-linux").name_assets(folder, version: "0.18.1")

      assert_equal builder("x86_64-linux").assets(version: "0.18.1").values.sort, named.sort
      assert_equal (named + musl).sort, Dir.children(folder).sort
      assert_equal old.first, File.read(File.join(folder, "fledge-runtime-0.18.1-x86_64-linux.tar.gz"))
      assert_empty builder("x86_64-linux").name_assets(folder, version: "0.18.1")
    end
  end

  # A platform's copyleft runtime travels in its default runtime's
  # artifact, so the run that takes one names both for its version.
  def test_a_copyleft_runtime_built_at_another_version_is_named_for_this_one_with_its_default
    Dir.mktmpdir do |folder|
      released = RuntimeBuilder.released("aarch64-linux")
      released.flat_map { |each| each.assets(version: "0.17.0").values }.each { |name| File.write(File.join(folder, name), name) }

      named = released.flat_map { |each| each.name_assets(folder, version: "0.18.1") }

      assert_equal released.flat_map { |each| each.assets(version: "0.18.1").values }.sort, named.sort
      assert_equal named.sort, Dir.children(folder).sort
      assert_equal "fledge-runtime-0.17.0-aarch64-linux-copyleft.tar.gz", File.read(File.join(folder, "fledge-runtime-0.18.1-aarch64-linux-copyleft.tar.gz"))
    end
  end

  def test_the_runtimes_folder_is_named_for_its_platform_alone
    assert_equal "fledge-runtime-aarch64-linux", builder("aarch64-linux").top
    assert_equal "fledge-runtime-#{Fledge::VERSION}-aarch64-linux.tar.gz", File.basename(builder("aarch64-linux").archive_path)
  end

  def test_a_unix_runtime_builds_only_on_its_own_platform
    darwin = Fledge::Platform.find("arm64-darwin")
    linux = Fledge::Platform.find("x86_64-linux")

    error = assert_raises(RuntimeError) { RuntimeBuilder.new(platform: darwin, host: linux).call }
    assert_equal "arm64-darwin runtimes build on arm64-darwin only; this is x86_64-linux", error.message
  end

  # Stands in for the builder where a recipe compiles, keeping the
  # commands it would run; readelf answers with no libraries needed.
  class Commands
    attr_reader :ran

    def initialize
      @ran = []
    end

    def run(*command, **)
      @ran << command
    end

    def capture(*)
      ""
    end

    def path(file)
      file
    end
  end

  # Commands that also reads runtime/sources.yml and answers a download
  # with its file name, for a recipe that builds a pinned source.
  class Pinned < Commands
    attr_reader :sources

    def initialize(sources)
      super()
      @sources = sources
    end

    def fetch(url, _sha256)
      File.basename(url)
    end
  end

  # Pinned commands whose tar writes the lines of Ruby's and OpenSSL's
  # sources the musl recipe edits, and that stop at Ruby's configure.
  class UnpackedMusl < Pinned
    Configured = Class.new(StandardError)

    def run(*command, chdir: nil, **)
      super
      raise Configured if command.include?("./configure") && chdir.to_s.end_with?("ruby")

      folder = command[command.index("-C") + 1] if command.first == "tar"
      write(folder) if folder
    end

    private def write(folder)
      if folder.end_with?("openssl")
        FileUtils.mkdir_p(File.join(folder, "include", "internal"))
        File.write(File.join(folder, "include", "internal", "common.h"), "getenv(\"SSL_CERT_FILE\")\n")
      elsif folder.end_with?("ruby")
        File.write(File.join(folder, "thread.c"),
          "    if (threadptr_initialized(target_th) && target_th->has_dedicated_nt) {\n")
      end
    end
  end

  # The musl runtime's Ruby is built from its source as Ruby wrote it:
  # Thread#name= on a thread that has ended crashed Ruby on musl until
  # ruby/ruby 6fdd452087, which the pinned snapshot of Ruby's master
  # holds, and the recipe edits no line of it.
  def test_a_musl_ruby_is_built_from_its_source_unedited
    Dir.mktmpdir do |dir|
      commands = UnpackedMusl.new(YAML.safe_load_file(File.join(RuntimeBuilder::ROOT, "runtime", "sources.yml")))
      recipe = RuntimeBuilder::Musl.new(builder: commands, build_dir: dir)
      commands.define_singleton_method(:platform) { Fledge::Platform.find("x86_64-linux-musl") }

      assert_raises(UnpackedMusl::Configured) { recipe.__send__(:unpack_ruby) }
      assert_equal "    if (threadptr_initialized(target_th) && target_th->has_dedicated_nt) {\n",
        File.read(File.join(dir, "sources", "ruby", "thread.c"))
    end
  end

  # A musl runtime keeps the bundled gems its own Ruby's source bundles,
  # which a later snapshot of Ruby's master may add to, and not
  # runtime/sources.yml's list of those of the prebuilt Rubies.
  def test_a_musl_runtime_keeps_the_bundled_gems_of_the_source_it_built
    Dir.mktmpdir do |dir|
      gems = File.join(dir, "sources", "ruby", "gems")
      FileUtils.mkdir_p(gems)
      File.write(File.join(gems, "bundled_gems"), "# gem-name version-to-bundle repository-url\n" \
        "minitest 6.1.0 https://github.com/minitest/minitest\nnewer 1.0.0 https://github.com/ruby/newer\n\n")
      recipe = RuntimeBuilder::Musl.new(builder: builder("x86_64-linux-musl"), build_dir: dir)

      assert_equal %w[minitest newer], recipe.__send__(:bundled_gems)
    end
  end

  # Ruby's psych extension asks pkg-config for libyaml before it looks
  # where configure says, so Ruby is configured with pkg-config's path
  # naming only the libraries built for it: under jdx/ruby's Ruby, which
  # puts its own lib/pkgconfig in PKG_CONFIG_PATH, a Mac's psych once
  # linked that Ruby's libyaml 0.2.5 in place of the pinned one.
  def test_ruby_is_configured_with_only_its_own_libraries_on_pkg_configs_path
    Dir.mktmpdir do |dir|
      commands = UnpackedMusl.new(YAML.safe_load_file(File.join(RuntimeBuilder::ROOT, "runtime", "sources.yml")))
      recipe = RuntimeBuilder::Musl.new(builder: commands, build_dir: dir)
      commands.define_singleton_method(:platform) { Fledge::Platform.find("x86_64-linux-musl") }

      assert_raises(UnpackedMusl::Configured) { recipe.__send__(:unpack_ruby) }
      env, configure = commands.ran.last
      assert_equal "./configure", configure
      assert_equal File.join(dir, "deps", "lib", "pkgconfig"), env.fetch("PKG_CONFIG_PATH")
    end
  end

  # A glibc runtime's every ELF file is held to the platform's glibc
  # floor, the programs the builder compiles as much as the Ruby's own
  # extensions, so a build machine's newer glibc cannot raise it unseen.
  def test_a_glibc_runtime_names_each_file_that_needs_a_newer_glibc_than_its_floor
    TestReaders.need(self, :elf)
    Dir.mktmpdir do |stage|
      {
        "launcher" => Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.34]),
        "bin/ruby" => Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.2.5 GLIBC_2.34 GLIBC_2.17]),
        "lib/libcrypt.so.2" => Binaries.elf(needed: %w[libc.so.6]),
        "lib/ruby/4.1.0+5/x86_64-linux/socket.so" => Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.2.5 GLIBC_2.41]),
        "lib/ruby/4.1.0+5/set.rb" => "class Set; end\n",
        "tools/appimage-runtime" => Binaries.elf,
      }.each do |path, bytes|
        FileUtils.mkdir_p(File.dirname(File.join(stage, path)))
        File.binwrite(File.join(stage, path), bytes)
      end

      assert_equal ["bin/ruby (2.34)", "launcher (2.34)", "lib/ruby/4.1.0+5/x86_64-linux/socket.so (2.41)"],
        RuntimeBuilder::Linux.above_glibc_floor(stage, "2.17", readers: TestReaders.all)
      assert_equal ["lib/ruby/4.1.0+5/x86_64-linux/socket.so (2.41)"],
        RuntimeBuilder::Linux.above_glibc_floor(stage, "2.34", readers: TestReaders.all)
    end
  end

  # gcc's analyzer checks every musl launcher source, warnings as errors,
  # as it does on glibc Linux, before anything links.
  def test_a_musl_compile_analyzes_each_source_before_it_links
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "prefix", "include", "ruby-4.0.0", "aarch64-linux-musl"))
      commands = Commands.new
      recipe = RuntimeBuilder::Musl.new(builder: commands, build_dir: dir)
      recipe.instance_variable_set(:@prefix, File.join(dir, "prefix"))
      sources = %w[unix.c scrub.c].map { |file| File.join(RuntimeBuilder::Recipe::LAUNCHER, file) }

      recipe.compile(File.join(dir, "launcher"), sources, "$ORIGIN/lib")

      analyzed = commands.ran.take(2)
      assert_equal sources, analyzed.map { |command| command[-3] }
      analyzed.each { |command| assert_equal %w[cc -fanalyzer -Werror -std=gnu11], command.take(4) }
      assert_includes commands.ran[2], "-O2"
    end
  end

  # The macOS launcher alone compiles documents.c, which takes the
  # documents Launch Services opened the app with, and links Carbon and
  # CoreServices for it; bin/ruby, which Launch Services never starts,
  # links neither. clang's analyzer checks documents.c with the rest.
  def test_only_the_macos_launcher_takes_the_documents_the_app_was_opened_with
    Dir.mktmpdir do |dir|
      prefix = File.join(dir, "prefix")
      FileUtils.mkdir_p(File.join(prefix, "include", "ruby-4.1.0", "arm64-darwin23"))
      FileUtils.mkdir_p(File.join(prefix, "lib"))
      FileUtils.touch(File.join(prefix, "lib", "libruby.4.1-static.a"))
      commands = Commands.new
      recipe = RuntimeBuilder::Darwin.new(builder: commands, build_dir: dir)
      recipe.instance_variable_set(:@prefix, prefix)
      documents = File.join(RuntimeBuilder::Recipe::LAUNCHER, "documents.c")

      recipe.compile(File.join(dir, "launcher"), recipe.__send__(:launcher_sources), "$ORIGIN/lib")
      launcher = commands.ran.dup
      commands.ran.clear
      recipe.compile(File.join(dir, "bin", "ruby"), recipe.__send__(:ruby_sources), "$ORIGIN/../lib")

      assert_includes launcher.select { |command| command.include?("--analyze") }.map { |command| command[-3] }, documents
      assert_equal %w[CoreFoundation CoreServices Carbon], frameworks_linked(launcher)
      assert_equal %w[CoreFoundation], frameworks_linked(commands.ran)
      refute_includes commands.ran.flatten, documents
    end
  end

  # The frameworks the link command among +commands+, the one with
  # -Wl,-pie, names.
  def frameworks_linked(commands)
    commands.find { |command| command.include?("-Wl,-pie") }.each_cons(2).select { |flag, _| flag == "-framework" }.map(&:last)
  end

  # A Windows runtime builds only on Windows of its own architecture,
  # where MSYS2's compilers run.
  def test_a_windows_runtime_builds_where_its_ruby_can_be_made
    linux = Fledge::Platform.find("x86_64-linux")

    %w[x64-mingw-ucrt aarch64-mingw-ucrt].each do |name|
      error = assert_raises(RuntimeError) { RuntimeBuilder.new(platform: Fledge::Platform.find(name), host: linux).call }
      assert_equal "#{name} runtimes build on #{name} only; this is x86_64-linux", error.message
    end
  end

  # A Ruby names a preview or a development build only in the
  # RUBY_DESCRIPTION it compiles into its program or library (version.h
  # and version.c), so the build reads it there, in every runtime's
  # layout, as far as the platform's name, which differs between an iOS
  # runtime's slices and an Android runtime's ABIs, and writes it into
  # the runtime for fledge build (Fledge::RuntimeContents).
  def test_the_runtimes_ruby_description_is_read_from_its_ruby_and_written_beside_it
    preview = "ruby 4.1.0preview1 (2026-10-11 master 2d08b5f42f)"
    library = -> (description) { "\x7FELF\0#{description}\0ruby: %s\0".b }
    stages = {
      preview => { "bin/ruby" => library.call("#{preview} [x86_64-linux]"), "lib/ruby/4.1.0+5/set.rb" => "" },
      "ruby 4.1.0dev (2026-11-10 master 0e25874222)" => {
        "ruby/bin/x64-ucrt-ruby410.dll" => library.call("ruby 4.1.0dev (2026-11-10 master 0e25874222) [x64-mingw-ucrt]\0ruby 4.1.0dev (2026-11-10 masterster 0e25874222)"),
        "ruby/bin/ruby.exe" => "MZ",
      },
      "#{preview} (iOS)" => %w[ios-arm64 ios-arm64-simulator].to_h { |slice| ["FledgeRuby.xcframework/#{slice}/FledgeRuby.framework/FledgeRuby", library.call("#{preview} [arm64-darwin]")] },
    }
    stages.each do |expected, files|
      Dir.mktmpdir do |stage|
        files.each { |path, bytes| FileUtils.mkdir_p(File.dirname(File.join(stage, path))) && File.binwrite(File.join(stage, path), bytes) }

        RuntimeBuilder::RubyDescription.write(stage)

        assert_equal "#{expected.delete_suffix(' (iOS)')}\n", File.read(File.join(stage, Fledge::RuntimeContents::DESCRIPTION))
      end
    end
  end

  # A runtime whose Ruby names no version, or two, is not built.
  def test_a_runtime_whose_ruby_names_no_one_description_is_refused
    Dir.mktmpdir do |stage|
      FileUtils.mkdir_p(File.join(stage, "bin"))
      File.binwrite(File.join(stage, "bin", "ruby"), "\x7FELF\0".b)
      error = assert_raises(RuntimeError) { RuntimeBuilder::RubyDescription.read(stage) }
      assert_equal "#{stage} holds no Ruby whose RUBY_DESCRIPTION names it", error.message

      FileUtils.mkdir_p(File.join(stage, "FledgeRuby.xcframework", "ios-arm64", "FledgeRuby.framework"))
      File.binwrite(File.join(stage, "bin", "ruby"), "ruby 4.1.0preview1 (2026-10-11 master 2d08b5f42f) [arm64-darwin]\0")
      File.binwrite(File.join(stage, "FledgeRuby.xcframework", "ios-arm64", "FledgeRuby.framework", "FledgeRuby"), "ruby 4.1.0 (2026-12-25 revision 0123456789) [arm64-darwin]\0")
      error = assert_raises(RuntimeError) { RuntimeBuilder::RubyDescription.read(stage) }
      assert_equal "#{stage} holds Rubies that describe themselves differently: ruby 4.1.0 (2026-12-25 revision 0123456789); " \
        "ruby 4.1.0preview1 (2026-10-11 master 2d08b5f42f)", error.message
    end
  end
end
