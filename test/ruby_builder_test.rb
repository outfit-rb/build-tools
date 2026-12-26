# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/linux_stage"
require_relative "support/patched_source"
require_relative "support/ruby_source_pin"
require_relative "support/ruby_source_tarball"
require_relative "support/without_gmp"
require_relative "../tasks/ruby_builder"

# The parts of rake ruby that need no compiler: the pins it reads, the
# pruning it does, and the license audit it runs before it archives. CI's legs build real
# rubies, and test/integration/built_app_test.rb runs them.
class RubyBuilderTest < Minitest::Test
  include WithoutGmp

  LEAKED = { "RUBYOPT" => "-rbundler/setup", "BUNDLE_GEMFILE" => "/nowhere/Gemfile", "RUBYLIB" => "/nowhere/lib" }.freeze

  def builder(name)
    RubyBuilder.new(platform: Outfit::Platform.find(name))
  end

  # bundle exec rake ruby sets RUBYOPT=-rbundler/setup, which the
  # miniruby of a cross build on the build machine cannot load without
  # rbconfig; the steps run as they do under ruby tasks/ruby_builder.rb.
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

  def test_a_step_runs_with_the_variables_it_is_given_before_its_command
    Dir.mktmpdir do |dir|
      out = File.join(dir, "seen")

      capture_io { builder("x86_64-linux").run({ "OUTFIT_STEP" => "set" }, RbConfig.ruby, "-e", "print ENV.fetch('OUTFIT_STEP')", out:, err: File.join(dir, "err")) }

      assert_equal "set", File.read(out)
    end
  end

  def test_the_programs_a_step_starts_are_given_a_path_as_it_is
    assert_equal "work/ruby", builder("x86_64-linux").path("work/ruby")
  end

  def test_a_captured_step_that_fails_raises_naming_its_command
    error = assert_raises(RuntimeError) { builder("x86_64-linux").capture(RbConfig.ruby, "-e", "exit 3") }

    assert_equal "#{RbConfig.ruby} -e exit 3 failed", error.message
  end

  def test_a_build_names_the_platforms_whose_computers_can_build_it
    assert_equal %w[x86_64-linux], builder("x86_64-linux").hosts
  end

  # Executable files, since a tool is found only as a program: a Windows
  # file with no extension is none.
  def tools_folder(*names)
    dir = Dir.mktmpdir
    names.each do |name|
      File.write(File.join(dir, name), "")
      File.chmod(0o755, File.join(dir, name))
    end
    dir
  end

  def test_a_tool_is_found_on_path_by_its_name
    dir = tools_folder("zstd.exe", "other.exe")

    assert_equal File.join(dir, "zstd.exe"), builder("x86_64-linux").which("absent.exe", "zstd.exe", env: { "PATH" => dir }, windows: false)
    assert_nil builder("x86_64-linux").which("zstd", env: { "PATH" => dir }, windows: false)
    assert_nil builder("x86_64-linux").which("zstd.exe", env: {}, windows: false)
  ensure
    FileUtils.rm_rf(dir)
  end

  def test_on_windows_a_tool_is_found_by_its_name_with_exe_too
    dir = tools_folder("zstd.exe")

    assert_equal File.join(dir, "zstd.exe"), builder("x64-mingw-ucrt").which("zstd", env: { "PATH" => dir }, windows: true)
  ensure
    FileUtils.rm_rf(dir)
  end

  def test_zstandard_files_are_decompressed_by_zstd_with_a_window_that_holds_llvms
    dir = tools_folder("zstd.exe", "7zz.exe")

    assert_equal [File.join(dir, "zstd.exe"), "-dc", "--long=31", "a.tar.zst"],
      builder("x86_64-linux").zst_decompression("a.tar.zst", env: { "PATH" => dir }, windows: true)
  ensure
    FileUtils.rm_rf(dir)
  end

  def test_zstandard_files_are_decompressed_by_7zz_where_the_computer_has_no_zstd
    dir = tools_folder("7zz.exe")

    assert_equal [File.join(dir, "7zz.exe"), "x", "-so", "-bd", "a.tar.zst"],
      builder("x86_64-linux").zst_decompression("a.tar.zst", env: { "PATH" => dir }, windows: true)
  ensure
    FileUtils.rm_rf(dir)
  end

  # tar reads what the decompressor writes, which here is a plain tar.
  def test_a_zstandard_tarball_is_unpacked_with_the_members_asked_for
    Dir.mktmpdir do |dir|
      tarball = File.join(dir, "from", "a.tar")
      FileUtils.mkdir_p(File.join(dir, "from"))
      File.write(File.join(dir, "from", "keep.txt"), "kept")
      File.write(File.join(dir, "from", "drop.txt"), "dropped")
      # GNU tar reads "C:" in an archive path as a host, so the archive is named from its folder.
      Dir.chdir(File.join(dir, "from")) { system("tar", "-cf", "a.tar", "keep.txt", "drop.txt", exception: true) }
      into = File.join(dir, "into")
      FileUtils.mkdir_p(into)
      sub = builder("x86_64-linux")
      sub.define_singleton_method(:zst_decompression) { |_archive| [RbConfig.ruby, "-e", "print File.binread(ARGV.first)", tarball] }

      sub.extract_tar_zst("a.tar.zst", into, "--exclude=drop.txt")

      assert_equal %w[keep.txt], Dir.children(into)
    end
  end

  def test_a_zstandard_tarball_that_tar_cannot_read_raises_naming_what_was_asked_for
    Dir.mktmpdir do |dir|
      sub = builder("x86_64-linux")
      sub.define_singleton_method(:zst_decompression) { |_archive| [RbConfig.ruby, "-e", "print 'not a tar'"] }

      error = assert_raises(RuntimeError) { capture_subprocess_io { sub.extract_tar_zst("a.tar.zst", dir, "--exclude=drop.txt") } }

      assert_equal "could not unpack --exclude=drop.txt from a.tar.zst", error.message
    end
  end

  def test_the_command_line_names_a_platform_and_whether_to_build_its_opt_in_ruby
    ios = RubyBuilder.command(%w[ios optin])

    assert_equal ["ios", true], [ios.platform.name, ios.opt_in?]
    assert_equal ["x86_64-linux", false], [RubyBuilder.command(%w[x86_64-linux]).platform.name, RubyBuilder.command(%w[x86_64-linux]).opt_in?]
  end

  def test_the_command_line_names_this_computers_platform_by_default
    assert_equal [Outfit::Platform.local.name, false], [RubyBuilder.command([]).platform.name, RubyBuilder.command([]).opt_in?]
  end

  def test_the_command_line_refuses_a_word_that_is_no_kind_of_ruby
    assert_raises(Outfit::UsageError) { RubyBuilder.command(%w[ios copyleft]) }
  end

  def with_env(variables)
    saved = ENV.to_h.slice(*variables.keys)
    ENV.update(variables)
    yield
  ensure
    variables.each_key { |name| saved.key?(name) ? ENV[name] = saved[name] : ENV.delete(name) }
  end

  # musl Linux builds its Ruby from source: Ruby's source pin, and the
  # pins of what its extensions link statically. Ruby's source is a
  # release's tarball, whose revision the license audit looks for in the
  # ruby's programs (inputs/licenses.yml, ruby).
  def test_musl_pins_the_sources_its_ruby_builds_from
    sources = builder("x86_64-linux").sources
    pins = sources.fetch("musl-ruby").merge("ruby" => sources.fetch("ruby"))
    ruby = YAML.safe_load_file(LicenseAudit::MAP).fetch("components").find { |entry| entry.fetch("id") == "ruby" }
    revision = ruby.fetch("embedded").first.fetch("evidence")

    assert_equal %w[ca-certificates libffi libyaml openssl ruby zlib], pins.keys.sort
    pins.each_value do |pin|
      assert_match(%r{\Ahttps://}, pin.fetch("url"))
      assert_match(/\A\h{64}\z/, pin.fetch("sha256"))
    end
    version = pins.dig("ruby", "version")
    assert_equal "https://cache.ruby-lang.org/pub/ruby/#{version[/\A\d+\.\d+/]}/ruby-#{version}.tar.gz", pins.dig("ruby", "url")
    assert_equal "https://github.com/ruby/ruby/tree/#{revision}", ruby.fetch("download")
    assert_equal "#{version} (#{revision})", ruby.fetch("version")
  end

  # llvm-mingw is pinned for each platform that builds the Windows
  # ruby, on Windows itself, and for each that reads a ruby's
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
      RubyBuilder::Linux.build_libxcrypt(commands, dir)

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

  # A pin names mirrors only where RubyBuilder#fetch_pin reads it, so
  # that a mirror is tried: RubyBuilder::Msys2, which reads
  # MSYS2's base archive, its signature, and the keyring;
  # .github/scripts/glibc-ruby.sh, which reads the AlmaLinux 10 Perl
  # packages through .github/scripts/fetch_pin.rb; RubyBuilder::Crypt;
  # and RubyBuilder::Gmp, whose pin LicenseAudit::SourceBundle reads with
  # its mirrors too.
  def test_only_the_pins_fetch_pin_reads_name_mirrors_and_each_is_https
    sources = builder("x86_64-linux").sources
    mirrored = mirrored_pins(sources)
    perls = sources.fetch("almalinux-10-perl").flat_map do |name, pin|
      pin.key?("platforms") ? pin.fetch("platforms").keys.map { |platform| ["almalinux-10-perl", name, "platforms", platform] } : [["almalinux-10-perl", name]]
    end

    assert_equal [%w[gmp], %w[msys2 base], %w[msys2 base signature], %w[msys2 keyring], %w[musl], *perls].sort, mirrored.keys.sort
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

  # A release publishes these beside each ruby, named as mise's
  # precompiled Rubies are (ReleaseName).
  def test_the_assets_are_named_for_the_version_and_platform
    assert_equal({
      archive: "ruby-1.2.3.x86_64_linux.tar.gz",
      sbom: "ruby-1.2.3.x86_64_linux.spdx.json",
      notices: "ruby-1.2.3.x86_64_linux.notices.txt",
    }, builder("x86_64-linux").assets(version: "1.2.3"))
    windows = builder("x64-mingw-ucrt")
    assert_equal "ruby-#{windows.ruby_version}.x86_64_windows.tar.gz", windows.assets.fetch(:archive)
  end

  # A build replaces every file an earlier build of the same ruby may
  # have left in the work folder, the source bundle of a ruby that ships
  # none among them, so that no stale file reaches the release.
  def test_a_build_replaces_the_source_bundle_an_earlier_build_left
    default = builder("x86_64-linux")

    refute default.assets.key?(:sources)
    assert_includes default.replaced_files, File.join(File.dirname(default.archive_path), "ruby-#{default.ruby_version}.x86_64_linux.sources.tar.gz")
    assert_includes default.replaced_files, default.key_path
  end

  # A Linux or Windows platform's opt-in ruby is built
  # whole, in a folder of its own, and published beside the default
  # ruby under names of its own.
  def test_an_opt_in_ruby_is_built_apart_and_named_for_its_platform_and_marked_optin
    linux = Outfit::Platform.find("x86_64-linux")
    opt_in = RubyBuilder.new(platform: linux, opt_in: true)
    default = builder("x86_64-linux")

    assert_equal({
      archive: "ruby-1.2.3.x86_64_linux_optin.tar.gz",
      sbom: "ruby-1.2.3.x86_64_linux_optin.spdx.json",
      notices: "ruby-1.2.3.x86_64_linux_optin.notices.txt",
      sources: "ruby-1.2.3.x86_64_linux_optin.sources.tar.gz",
    }, opt_in.assets(version: "1.2.3"))
    assert_equal opt_in.assets.fetch(:archive), File.basename(opt_in.archive_path)
    assert_equal ["ruby-x86_64_linux_optin", "ruby-x86_64_linux"], [opt_in.top, default.top]
    assert_equal "#{default.build_dir}-optin", opt_in.build_dir
    refute_equal default.key_path, opt_in.key_path
    windows = RubyBuilder.new(platform: Outfit::Platform.find("aarch64-mingw-ucrt"), opt_in: true)
    assert_equal "ruby-1.2.3.arm64_windows_optin.tar.gz", windows.assets(version: "1.2.3").fetch(:archive)
  end

  # Every platform has an opt-in ruby, the phones' included
  # (docs/contributors/licensing.md, "Two rubies").
  def test_every_platform_has_an_opt_in_ruby
    assert_equal "ruby-macos_optin", RubyBuilder.new(platform: Outfit::Platform.find("arm64-darwin"), opt_in: true).top
    assert_equal "ruby-ios_optin", RubyBuilder.new(platform: RubyBuilder.platform("ios"), opt_in: true).top
  end

  # Only a glibc Linux ruby gives a program's object code for relinking
  # (RubyBuilder::Linux#relink): no other recipe links LGPL code into a
  # program, and an opt-in ruby made of its default ruby's files holds none.
  def test_no_ruby_but_a_glibc_linux_one_gives_object_code_to_link_again
    darwin = Outfit::Platform.find("arm64-darwin")

    assert_empty RubyBuilder.new(platform: darwin).recipe.relink("stage")
    assert_empty RubyBuilder.new(platform: darwin, opt_in: true).recipe.relink("stage")
  end

  # An opt-in ruby that holds what its platform's default ruby holds is
  # that ruby's files, from the default ruby's archive: its recipe
  # builds the default ruby, or reuses it, and Ruby is compiled once.
  def test_an_opt_in_ruby_that_holds_what_the_default_holds_is_copied_from_the_default
    musl = Outfit::Platform.find("aarch64-linux-musl")
    without_gmp do
      opt_in = RubyBuilder.new(platform: musl, opt_in: true)
      recipe = opt_in.recipe

      assert_instance_of RubyBuilder::DefaultCopy, recipe
      assert_equal ["aarch64-linux-musl"], recipe.hosts
      refute_predicate recipe.default, :opt_in?
      assert_equal [musl, opt_in.build_dir.delete_suffix("-optin")], [recipe.default.platform, recipe.default.build_dir]
      assert_instance_of RubyBuilder::Musl, RubyBuilder.new(platform: musl).recipe
    end
    # The license map lists GMP for the musl opt-in ruby, which holds more.
    assert_instance_of RubyBuilder::Musl, RubyBuilder.new(platform: musl, opt_in: true).recipe
  end

  # glibc Linux's opt-in ruby holds libxcrypt, which its default ruby
  # doesn't, so its own recipe builds it.
  def test_a_glibc_linux_opt_in_ruby_is_built_by_its_platforms_recipe
    assert_instance_of RubyBuilder::Linux, RubyBuilder.new(platform: Outfit::Platform.find("aarch64-linux"), opt_in: true).recipe
  end

  def test_a_copied_opt_in_ruby_holds_the_default_rubys_files_but_its_notices
    Dir.mktmpdir do |directory|
      tree = File.join(directory, "ruby-macos")
      { "bin/ruby" => "ruby", "lib/ruby/4.1.0/set.rb" => "", "notices/NOTICES.txt" => "default's", "notices/sources/x/BUILD.txt" => "" }.each do |name, text|
        FileUtils.mkdir_p(File.dirname(File.join(tree, name)))
        File.write(File.join(tree, name), text)
      end
      File.symlink("ruby", File.join(tree, "bin", "ruby-link"))
      archive = File.join(directory, "ruby-4.0.1.macos.tar.gz")
      capture_io { ReleaseArchive.pack(tree, archive, top: "ruby-macos") }
      default = Struct.new(:call, :top).new(archive, "ruby-macos")
      stage = File.join(directory, "optin", "stage", "ruby-macos_optin")
      FileUtils.mkdir_p(stage)

      RubyBuilder::DefaultCopy.new(recipe: nil, default:).build(stage)

      assert_equal %w[bin/ruby bin/ruby-link lib/ruby/4.1.0/set.rb], Dir.glob("**/*", base: stage).reject { |name| File.directory?(File.join(stage, name)) }.sort
      assert_equal "ruby", File.readlink(File.join(stage, "bin", "ruby-link"))
    end
  end

  # A default ruby leaves out each copy of code Ruby's LEGAL lists anew
  # under a license the policy allows only in the opt-in ruby, and its
  # notices list each; the opt-in ruby copied from it puts each back,
  # from Ruby's source, as Ruby installs it.
  def test_a_default_ruby_leaves_out_what_only_the_opt_in_ruby_holds_and_the_opt_in_ruby_puts_it_back
    Dir.mktmpdir do |directory|
      legal = "= LEGAL\n\n[lib/rdoc/icons]\n[lib/new]\n\n  Under the {CC-BY}[https://creativecommons.org/licenses/by/2.5/].\n"
      sources, downloads = RubySourceTarball.write(directory, { "LEGAL" => legal, "lib/new/icon.png" => "an icon" })
      map = YAML.safe_load_file(LicenseAudit::MAP)
      map.fetch("components").find { |entry| entry.fetch("id") == "ruby" }["legal"] = [{ "paths" => ["lib/rdoc/icons"], "license" => "CC-BY-2.5" }]
      File.write(map_path = File.join(directory, "licenses.yml"), YAML.dump(map))
      tree = LinuxStage.write(File.join(directory, "ruby-x86_64_linux"), libxcrypt: false)
      FileUtils.mkdir_p(File.join(tree, "lib/ruby/4.0.0/new"))
      File.write(File.join(tree, "lib/ruby/4.0.0/new/icon.png"), "an icon")
      builder = RubyBuilder.new(platform: Outfit::Platform.find("x86_64-linux"), sources:, downloads:)

      out, = capture_io { builder.leave_out(tree, readers: TestReaders.all, map: map_path) }

      assert_equal "x86_64-linux: left out lib/ruby/4.0.0/new/icon.png, which only the opt-in ruby holds\n", out
      opt_in = RubyBuilder.new(platform: Outfit::Platform.find("x86_64-linux"), sources:, downloads:, opt_in: true)
      assert_nil opt_in.leave_out(tree, readers: TestReaders.all, map: map_path)
      refute_path_exists File.join(tree, "lib/ruby/4.0.0/new/icon.png")
      assert_equal "#{RubyBuilder::LEFT_OUT}lib/new/icon.png\tlib/ruby/4.0.0/new/icon.png\n", File.read(File.join(tree, LicenseAudit::LEFT_OUT))

      archive = File.join(directory, "ruby-4.0.1.x86_64_linux.tar.gz")
      capture_io { ReleaseArchive.pack(tree, archive, top: builder.top) }
      builder.define_singleton_method(:call) { archive }
      stage = File.join(directory, "optin", "stage", "ruby-x86_64_linux_optin")
      FileUtils.mkdir_p(stage)
      RubyBuilder::DefaultCopy.new(recipe: nil, default: builder).build(stage)

      assert_equal "an icon", File.read(File.join(stage, "lib/ruby/4.0.0/new/icon.png"))
      out, = capture_io { builder.leave_out(stage, readers: TestReaders.all) }
      assert_empty out
      assert_path_exists File.join(stage, "lib/ruby/4.0.0/new/icon.png")
      assert_equal 0o644, File.stat(File.join(stage, "lib/ruby/4.0.0/new/icon.png")).mode & 0o777 unless Gem.win_platform?
      refute_path_exists File.join(stage, "notices")
    end
  end

  # rake "ruby[PLATFORM,optin]" and ruby tasks/ruby_builder.rb
  # PLATFORM optin build the opt-in ruby, and nothing after the
  # platform its default one.
  def test_the_word_after_the_platform_chooses_the_opt_in_ruby
    assert_equal [true, false], [RubyBuilder.opt_in?("optin"), RubyBuilder.opt_in?(nil)]
    error = assert_raises(Outfit::UsageError) { RubyBuilder.opt_in?("copyleft") }
    assert_equal "copyleft is not a kind of ruby: write optin for the platform's opt-in ruby, or nothing for its default ruby", error.message
  end

  # The release's files job tells a platform's files apart, so that a
  # platform whose job uploaded only some of them stands out.
  def test_a_release_s_assets_are_grouped_by_the_platform_whose_job_builds_them
    by_platform = RubyBuilder.platform_assets
    ruby = "ruby-#{builder('x86_64-linux').ruby_version}"

    assert_equal [*Outfit::Platform.names, "ios", "android"].sort, by_platform.keys.sort
    assert_includes by_platform.fetch("x86_64-linux"), "#{ruby}.x86_64_linux_optin.tar.gz"
    assert_equal %W[#{ruby}.macos.notices.txt #{ruby}.macos.spdx.json #{ruby}.macos.tar.gz #{ruby}.macos_optin.notices.txt #{ruby}.macos_optin.sources.tar.gz #{ruby}.macos_optin.spdx.json #{ruby}.macos_optin.tar.gz],
      by_platform.fetch("arm64-darwin")
    assert_equal RubyBuilder.release_assets, by_platform.values.flatten.sort
    assert_equal by_platform.fetch("ios").map { |name| name.sub(".ios", ".visionos") }, RubyBuilder.platform_assets(asked: ["visionos"]).fetch("visionos")
  end

  # glibc Linux's opt-in ruby ships an LGPL library, libxcrypt, so its
  # releases carry its source; and where the license map lists GMP for an
  # opt-in ruby, as for musl Linux's and macOS's, GMP's. A default
  # ruby of Linux or macOS ships none. Both Windows rubies hold Ruby's win32/win32.c and
  # include/ruby/win32.h, under GPL-1.0-or-later OR Artistic-1.0-Perl,
  # whose source they carry. The phones' opt-in rubies hold GMP, and
  # their default rubies nothing that asks for source.
  def test_a_release_publishes_every_platforms_assets_and_the_sources_where_they_ship
    assets = RubyBuilder.release_assets
    ruby = "ruby-#{builder('x86_64-linux').ruby_version}"

    assert_equal 65, assets.size
    assert_equal assets.sort, assets
    refute_includes assets, "#{ruby}.arm64_linux.sources.tar.gz"
    %w[x86_64_linux_musl_optin arm64_linux_musl_optin macos_optin ios_optin android_optin].each { |word| assert_includes assets, "#{ruby}.#{word}.sources.tar.gz" }
    refute_includes assets, "#{ruby}.macos.sources.tar.gz"
    %w[x86_64_windows x86_64_windows_optin arm64_windows arm64_windows_optin].each { |word| assert_includes assets, "#{ruby}.#{word}.sources.tar.gz" }
    refute_includes assets, "#{ruby}.x86_64_linux_musl.sources.tar.gz"
    refute_includes assets, "#{ruby}.macos.sources.tar.gz"
    assert_includes assets, "#{ruby}.macos.spdx.json"
    %w[x86_64_linux arm64_linux].each do |word|
      assert_includes assets, "#{ruby}.#{word}_optin.tar.gz"
      assert_includes assets, "#{ruby}.#{word}_optin.sources.tar.gz"
    end
    assert_includes assets, "#{ruby}.x86_64_linux_musl_optin.tar.gz"
    assert_includes assets, "#{ruby}.x86_64_windows_optin.notices.txt"
    assert_includes assets, "#{ruby}.android_optin.spdx.json"
    %w[ios android].each { |word| refute_includes assets, "#{ruby}.#{word}.sources.tar.gz" }
  end

  # Every platform's opt-in ruby is published beside its default ruby,
  # and built after it.
  def test_a_release_publishes_every_platforms_opt_in_ruby_beside_its_default
    %w[aarch64-linux x86_64-linux-musl x64-mingw-ucrt arm64-darwin ios android].each do |name|
      assert_equal [[name, false], [name, true]], RubyBuilder.released(name).map { |each| [each.platform.name, each.opt_in?] }
    end
  end

  def files(root)
    Dir.glob("**/*", base: root).select { |path| File.file?(File.join(root, path)) }.sort
  end

  def test_license_writes_the_notices_and_sbom_of_a_runtime_that_meets_the_policy
    Dir.mktmpdir do |stage|
      report = nil
      out, = Dir.mktmpdir { |folder| capture_io { report = LinuxStage.builder("x86_64-linux", folder).license(LinuxStage.write(stage, libxcrypt: false), readers: TestReaders.all) } }

      assert_equal "x86_64-linux: 6 files in 8 components meet the license policy\n", out
      assert_empty report.violations
      assert_equal %w[NOTICES.txt sbom.spdx.json], Dir.children(File.join(stage, "notices")).sort
      refute_includes File.read(File.join(stage, "notices/NOTICES.txt")), "libxcrypt"
      sbom = JSON.parse(File.read(File.join(stage, "notices/sbom.spdx.json")))
      commit = LicenseAudit.origin.commit
      assert_equal "ruby-x86_64_linux", sbom.fetch("name")
      assert_equal ["Tool: outfit-license-audit-#{commit}"], sbom.dig("creationInfo", "creators")
      assert_equal %w[./bin/ruby ./lib/libruby.so.4.1 ./lib/libruby.so.4.1.0 ./lib/ruby/4.0.0/openssl.rb ./lib/ruby/4.0.0/set.rb ./libexec/cert.pem],
        sbom.fetch("files").map { |file| file.fetch("fileName") }
    end
  end

  # A default glibc Linux ruby's libruby holds musl's hash functions, so its
  # notices have each of their licenses, with the text of crypt_des.c's,
  # which musl's COPYRIGHT only names, and of crypt_md5.c's, which it
  # doesn't, and its SBOM gives libruby each.
  def test_a_default_glibc_rubys_notices_and_sbom_have_musls_crypt_and_each_of_its_licenses
    Dir.mktmpdir do |stage|
      Dir.mktmpdir { |folder| capture_io { LinuxStage.builder("x86_64-linux", folder).license(LinuxStage.write(stage, libxcrypt: false), readers: TestReaders.all) } }

      notices = File.read(File.join(stage, "notices/NOTICES.txt"), encoding: "UTF-8")
      version = YAML.safe_load_file(File.expand_path("../inputs/sources.yml", __dir__)).dig("musl", "version")
      assert_includes notices, "musl's crypt, which backs String#crypt\n  Version: #{version}\n  License: MIT AND BSD-2-Clause AND BSD-3-Clause AND LicenseRef-public-domain"
      assert_includes notices, "Copyright (c) 1994 David Burren"
      assert_includes notices, "Copyright (c) 2003 Poul-Henning Kamp"
      assert_includes notices, "No copyright is claimed, and the software is hereby placed in the public"
      assert_includes notices, "=== musl/COPYRIGHT"
      libruby = JSON.parse(File.read(File.join(stage, "notices/sbom.spdx.json"))).fetch("files").find { |file| file["fileName"] == "./lib/libruby.so.4.1.0" }
      %w[MIT BSD-2-Clause BSD-3-Clause LicenseRef-public-domain].each { |license| assert_includes libruby.fetch("licenseConcluded").split(/ AND |[()]/), license }
    end
  end

  # The paths of Ruby's LEGAL that the audit placed by itself go in a
  # record for ruby-issues.yml, which a ruby with none leaves out.
  def test_license_records_the_paths_of_legal_to_map
    cc0 = "[ccan/str/str.h]\n[ccan/new.h]\n\n  Under the {CC0}[https://creativecommons.org/choose/zero/].\n"
    legal = "#{RubySourceTarball::LEGAL.sub("[ccan/str/str.h]\n", '')}\n#{cc0}"
    Dir.mktmpdir do |directory|
      sources, downloads = RubySourceTarball.write(directory, { "LEGAL" => legal })
      builder = RubyBuilder.new(platform: Outfit::Platform.find("x86_64-linux"), sources:, downloads:, work: File.join(directory, "work"))
      stage = LinuxStage.write(File.join(directory, "stage"), libxcrypt: false)

      out, = capture_io { builder.license(stage, readers: TestReaders.all) }

      found = "Ruby's LEGAL lists ccan/new.h under the terms of ccan/str/str.h, CC0-1.0, and inputs/licenses.yml's legal doesn't name it"
      assert_includes out, "x86_64-linux: to map: #{found}\n"
      assert_equal "#{found}\n", File.read(builder.unmapped_path)

      mapped = File.join(directory, "mapped")
      FileUtils.mkdir_p(mapped)
      sources, downloads = RubySourceTarball.write(mapped)
      FileUtils.rm_rf(File.join(stage, "notices"))
      capture_io { RubyBuilder.new(platform: Outfit::Platform.find("x86_64-linux"), sources:, downloads:, work: File.join(directory, "work")).license(stage, readers: TestReaders.all) }
      refute_path_exists builder.unmapped_path
    end
  end

  # An opt-in ruby's notices send its recipient to its own source
  # bundle, and its SBOM names it, not the default ruby beside it.
  def test_license_names_the_opt_in_ruby_in_its_notices_and_sbom
    Dir.mktmpdir do |stage|
      opt_in = nil
      Dir.mktmpdir do |folder|
        opt_in = LinuxStage.builder("x86_64-linux", folder, opt_in: true)
        capture_io { opt_in.license(LinuxStage.write(stage), readers: TestReaders.all) }
      end

      notices = File.read(File.join(stage, "notices/NOTICES.txt"))
      libxcrypt = YAML.safe_load_file(File.expand_path("../inputs/sources.yml", __dir__)).dig("libxcrypt", "version")
      assert_includes notices, "libxcrypt, which backs String#crypt\n  Version: #{libxcrypt}\n  License: LGPL-2.1-or-later"
      assert_includes notices, "/releases/download/TAG/ruby-#{opt_in.ruby_version}.x86_64_linux_optin.sources.tar.gz"
      assert_includes notices, "=== libxcrypt/COPYING.LIB"
      refute_includes notices, ".x86_64_linux.sources.tar.gz"
      assert_equal "ruby-x86_64_linux_optin", JSON.parse(File.read(File.join(stage, "notices/sbom.spdx.json"))).fetch("name")
    end
  end

  # libxcrypt is LGPL-2.1-or-later, which licensing.md allows only in
  # the opt-in ruby, so no entry of the default ruby's owns it.
  def test_license_refuses_libxcrypt_in_a_glibc_linux_default_ruby
    Dir.mktmpdir do |stage|
      error = Dir.mktmpdir { |folder| assert_raises(LicenseAudit::Failure) { capture_io { LinuxStage.builder("x86_64-linux", folder).license(LinuxStage.write(stage), readers: TestReaders.all) } } }
      assert_includes error.message, "unaccounted: lib/libcrypt.so.2"
    end
  end

  # The notices hold the LEGAL of the Ruby source the ruby is built from,
  # the tarball its Ruby pin names, whichever Ruby that is.
  def test_license_gives_the_notices_the_legal_of_the_ruby_source_its_pin_names
    Dir.mktmpdir do |stage|
      Dir.mktmpdir { |folder| capture_io { LinuxStage.builder("x86_64-linux", folder).license(LinuxStage.write(stage, libxcrypt: false), readers: TestReaders.all) } }

      assert_includes File.read(File.join(stage, "notices/NOTICES.txt"), encoding: "UTF-8"), "=== ruby/LEGAL\n\n#{RubySourceTarball::LEGAL.strip}\n"
    end
  end

  # The build's gate: a ruby that breaks the policy is never archived.
  def test_license_refuses_a_runtime_with_libxcrypt_linked_into_bin_ruby_or_a_gpl_gem
    Dir.mktmpdir do |stage|
      LinuxStage.write(stage)
      File.binwrite(File.join(stage, "bin/ruby"), Binaries.elf(needed: %w[libc.so.6], payload: "#{RubySourcePin.revision} /rustc/4eb161250e340c8f48f66e2b929ef4a5bed7c181/ GCC: ( yescrypt-ROMhash"))
      gems = File.join(stage, "lib/ruby/gems/4.0.0")
      write_spec(gems, "copyleft", "1.0.0", licenses: ["GPL-3.0-only"])
      FileUtils.mkdir_p(File.join(gems, "gems/copyleft-1.0.0"))
      File.write(File.join(gems, "gems/copyleft-1.0.0/copyleft.rb"), "")

      error = Dir.mktmpdir { |folder| assert_raises(LicenseAudit::Failure) { LinuxStage.builder("x86_64-linux", folder).license(stage, readers: TestReaders.all) } }
      assert_includes error.message, "static-copyleft: bin/ruby: holds libxcrypt's code"
      assert_includes error.message, "gem-copyleft-1.0.0 is GPL-3.0-only, which the policy does not allow"
      refute_path_exists File.join(stage, "notices")
    end
  end

  # nkf's ext/java goes from the installed gem and from its .gem, which
  # RubyGems still verifies and installs.
  def test_prune_left_out_removes_nkfs_java_sources_from_the_gem_and_its_cache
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

      RubyBuilder::Pruning.prune_left_out(gems)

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

  # rdoc's Silk icons, CC-BY-2.5, which no template, stylesheet, or
  # script of Darkfish names, go from the gem and from its .gem, and
  # Darkfish's scripts stay.
  def test_prune_left_out_removes_rdocs_silk_icons_from_the_gem_and_its_cache
    Dir.mktmpdir do |gems|
      darkfish = "lib/rdoc/generator/template/darkfish"
      files = { "#{darkfish}/js/darkfish.js" => "// darkfish\n", "#{darkfish}/images/add.png" => "png", "#{darkfish}/images/zoom.png" => "png" }
      files.each do |name, content|
        FileUtils.mkdir_p(File.dirname(File.join(gems, "gems/rdoc-8.1.0", name)))
        File.write(File.join(gems, "gems/rdoc-8.1.0", name), content)
      end
      spec = Gem::Specification.new do |gem|
        gem.name = "rdoc"
        gem.version = "8.1.0"
        gem.summary = "rdoc"
        gem.authors = ["x"]
        gem.files = files.keys
      end
      FileUtils.mkdir_p(File.join(gems, "cache"))
      capture_io { Dir.chdir(File.join(gems, "gems/rdoc-8.1.0")) { Gem::Package.build(spec, true, false, File.join(gems, "cache/rdoc-8.1.0.gem")) } }

      RubyBuilder::Pruning.prune_left_out(gems)

      refute_path_exists File.join(gems, "gems/rdoc-8.1.0", darkfish, "images")
      assert_path_exists File.join(gems, "gems/rdoc-8.1.0", darkfish, "js/darkfish.js")
      package = Gem::Package.new(File.join(gems, "cache/rdoc-8.1.0.gem"))
      package.verify
      assert_equal ["#{darkfish}/js/darkfish.js"], package.contents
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

      removed = RubyBuilder::Pruning.prune(ruby, %w[csv bigdecimal])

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
  # against libruby in $(libdir), and bin/ruby and the extensions load it,
  # so a ruby keeps it beside lib/ruby, with libxcrypt, which it links,
  # and the links that name each as its users were linked with;
  # libxcrypt's static library and crypt.h stay out, and so do zlib's,
  # whose shared library every Linux provides. OpenSSL's and libyaml's
  # headers, static libraries, and pkg-config files come, from the prefix
  # the Ruby's libraries were built into, so that a gem compiled against
  # the ruby links the OpenSSL its Ruby has.
  def test_a_unix_runtime_keeps_the_shared_libruby_and_the_libraries_gems_compile_against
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
        lib/libruby.so.4.1.0
        lib/libcrypt.so.2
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
      File.symlink("libruby.so.4.1.0", File.join(prefix, "lib/libruby.so.4.1"))
      File.symlink("libruby.so.4.1", File.join(prefix, "lib/libruby.so"))
      File.symlink("libcrypt.so.2", File.join(prefix, "lib/libcrypt.so"))
      %w[openssl libssl libcrypto yaml-0.1].each do |name|
        File.write(File.join(prefix, "lib/pkgconfig/#{name}.pc"), "prefix=${pcfiledir}/../..\nlibdir=${prefix}/lib\n")
      end
      FileUtils.mkdir_p(File.join(prefix, "lib/ruby/gems/4.1.0+5/specifications"))
      commands = Recording.new(platform: Outfit::Platform.find("x86_64-linux"))
      recipe = RubyBuilder::Linux.new(builder: commands, build_dir: dir)
      recipe.instance_variable_set(:@prefix, prefix)
      recipe.instance_variable_set(:@built, Struct.new(:deps, :bundled_gems).new(prefix, []))
      stage = File.join(dir, "stage")

      recipe.__send__(:copy_ruby, stage)

      assert_equal %w[lib/libcrypto.a lib/libssl.a lib/libyaml.a], kept(stage).grep(/\.a\z/).sort
      assert_equal %w[lib/libcrypt.so lib/libcrypt.so.2 lib/libruby.so lib/libruby.so.4.1 lib/libruby.so.4.1.0],
        kept(stage).grep(/\.so/).sort
      assert_equal "libruby.so.4.1", File.readlink(File.join(stage, "lib/libruby.so"))
      assert_equal "libcrypt.so.2", File.readlink(File.join(stage, "lib/libcrypt.so"))
      assert_equal %w[lib/pkgconfig/libcrypto.pc lib/pkgconfig/libssl.pc lib/pkgconfig/openssl.pc lib/pkgconfig/yaml-0.1.pc],
        kept(stage).grep(%r{\Alib/pkgconfig/}).sort
      assert_equal %w[include/openssl/ssl.h include/ruby-4.1.0+5/ruby.h include/yaml.h], kept(stage).grep(%r{\Ainclude/}).sort
      assert_empty commands.ran, "the archive's pruning stripped libruby already"
    end
  end

  # A builder for +name+, whose ruby builds Ruby from source.
  def from_source(name, dir)
    sources = YAML.safe_load_file(File.join(RubyBuilder::ROOT, "inputs", "sources.yml"))
    File.write(File.join(dir, "sources.yml"), YAML.dump(sources))
    RubyBuilder.new(platform: Outfit::Platform.find(name), sources: File.join(dir, "sources.yml"), rubies: File.join(dir, "rubies")).tap do |builder|
      # Asking the computer's compilers for their versions (Key.toolchain)
      # would make each key a process or two slower.
      builder.define_singleton_method(:toolchain) { { "cc --version" => "cc 14" } }
    end
  end

  # Stands in for the Ruby built from source in the ruby's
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

  # A ruby builds its Ruby from source in its own build, as Outfit's
  # Ruby archive is built,
  # and the ruby then keeps what that source bundles and the libraries
  # its extensions were built with, for gems to compile against.
  def test_a_unix_runtime_builds_its_ruby_from_source
    Dir.mktmpdir do |dir|
      builder = from_source("x86_64-linux", dir)
      built = Built.new(File.join(dir, "built"))
      recipe = RubyBuilder::Linux.new(builder:, build_dir: File.join(dir, "build"))
      archive = recipe.__send__(:ruby_archive)
      recipe.define_singleton_method(:ruby_archive) { built }

      prefix = capture_subprocess_io { recipe.__send__(:unpack_ruby) } && built.prefix

      assert_equal builder.sources.fetch("ruby"), archive.pins.fetch("ruby")
      assert_equal File.join(dir, "build", "ruby-build", "x86_64-linux", "deps"), archive.deps
      assert_equal 1, built.builds
      assert_equal "built", File.read(File.join(prefix, "ruby"))
      assert_equal built.deps, recipe.__send__(:gem_libraries)
      assert_equal %w[rake debug], recipe.__send__(:bundled_gems)
    end
  end

  # A ruby whose Ruby has the inputs an earlier build's had unpacks the
  # Ruby that build kept, and compiles none, however much else of the
  # ruby changed; another Ruby is compiled, and kept beside it.
  def test_a_unix_runtime_reuses_the_ruby_an_earlier_build_compiled_from_the_same_inputs
    Dir.mktmpdir do |dir|
      builder = from_source("x86_64-linux", dir)
      compile = lambda do |into|
        Built.new(File.join(dir, into)).tap do |built|
          recipe = RubyBuilder::Linux.new(builder:, build_dir: File.join(dir, "build"))
          recipe.define_singleton_method(:ruby_archive) { built }
          capture_subprocess_io { recipe.__send__(:unpack_ruby) }
        end
      end
      first = compile.call("first")
      again = compile.call("again")

      assert_equal [1, 0], [first.builds, again.builds]
      assert_equal "built", File.read(File.join(again.prefix, "ruby"))
      builder.sources.fetch("ruby")["sha256"] = "0" * 64

      assert_equal 1, compile.call("moved").builds
      assert_equal 2, Dir.children(File.join(dir, "rubies")).grep(/\.tar\.gz\z/).size
    end
  end

  # Outfit's build of OpenSSL and libyaml writes its folder into
  # their pkg-config files, which must name the ruby's own folder
  # wherever the ruby is unpacked, as jdx/ruby's do.
  def test_a_gem_librarys_pkg_config_file_names_the_folder_it_is_in
    Dir.mktmpdir do |dir|
      deps = File.join(dir, "deps")
      make_files(deps, %w[include/yaml.h lib/libyaml.a])
      FileUtils.mkdir_p(File.join(deps, "lib/pkgconfig"))
      File.write(File.join(deps, "lib/pkgconfig/yaml-0.1.pc"), "prefix=#{deps}\nlibdir=#{deps}/lib\nincludedir=${prefix}/include\n")
      stage = File.join(dir, "stage")

      RubyBuilder::Unix.copy_gem_libraries(deps, stage)

      assert_equal "prefix=${pcfiledir}/../..\nlibdir=${pcfiledir}/../../lib\nincludedir=${prefix}/include\n",
        File.read(File.join(stage, "lib/pkgconfig/yaml-0.1.pc"))
    end
  end

  # A build whose programs spell a path another way than Ruby does (MSYS2
  # writes C:/work/deps as /c/work/deps) leaves that spelling in the files,
  # and the ruby's copy names the folder it is in all the same.
  def test_a_gem_librarys_pkg_config_file_names_the_folder_it_is_in_whatever_the_builds_spelling
    Dir.mktmpdir do |dir|
      deps = File.join(dir, "deps")
      make_files(deps, %w[include/openssl/ssl.h lib/libssl.a])
      FileUtils.mkdir_p(File.join(deps, "lib/pkgconfig"))
      File.write(File.join(deps, "lib/pkgconfig/libssl.pc"), "prefix=/c/work/deps\nlibdir=/c/work/deps/lib\nincludedir=${prefix}/include\n")
      stage = File.join(dir, "stage")

      RubyBuilder::Recipe.copy_gem_libraries(deps, stage, named: "/c/work/deps")

      assert_equal "prefix=${pcfiledir}/../..\nlibdir=${pcfiledir}/../../lib\nincludedir=${prefix}/include\n",
        File.read(File.join(stage, "lib/pkgconfig/libssl.pc"))
      assert_path_exists File.join(stage, "include/openssl/ssl.h")
    end
  end

  # A builder that keeps the commands a recipe runs instead of running
  # them, and is otherwise the real one.
  class Recording < RubyBuilder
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

      RubyBuilder::Pruning.prune_bin(bin, %w[bootsnap])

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
        bin/libz-1.dll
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

      RubyBuilder::Pruning.prune_windows(tree, %w[csv fiddle])

      assert_equal %w[
        LICENSE.txt
        bin/bundle
        bin/bundle.bat
        bin/gem.cmd
        bin/libz-1.dll
        bin/ruby.exe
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

  # Ruby's own tree names the folder of its library: MAJOR.MINOR.0 for a
  # release, with its ABI version for a preview or a snapshot of master.
  def test_ruby_abi_is_the_folder_that_holds_rubygems
    Dir.mktmpdir do |ruby|
      FileUtils.mkdir_p(File.join(ruby, "gems/4.1.0+5"))
      FileUtils.mkdir_p(File.join(ruby, "site_ruby/4.1.0+5"))
      error = assert_raises(RuntimeError) { RubyBuilder.ruby_abi(ruby) }
      assert_equal "#{ruby} holds no one Ruby standard library: ", error.message

      FileUtils.mkdir_p(File.join(ruby, "4.1.0+5"))
      File.write(File.join(ruby, "4.1.0+5/rubygems.rb"), "module Gem; end\n")
      assert_equal "4.1.0+5", RubyBuilder.ruby_abi(ruby)
    end
  end

  # Ruby's install names the folder of its headers for the folder of its
  # library, ruby-4.1.0+5 beside lib/ruby/4.1.0+5.
  def test_ruby_headers_are_named_for_rubys_library
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "lib/ruby/4.1.0+5"))

      assert_equal File.join(root, "include", "ruby-4.1.0+5"), RubyBuilder.ruby_headers(root)
    end
  end

  def test_the_extension_api_of_a_static_ruby_is_its_rbconfigs_ruby_version
    Dir.mktmpdir do |build|
      File.write(File.join(build, "rbconfig.rb"), %(  CONFIG["MAJOR"] = "4"\n  CONFIG["ruby_version"] = "4.1.0+5"\n))
      assert_equal "4.1.0+5-static", RubyBuilder::Mobile.extension_api(build)
      File.write(File.join(build, "rbconfig.rb"), %(  CONFIG["ENABLE_SHARED"] = "no"\n  CONFIG["ruby_version"] = "4.1.0+5"\n))
      assert_equal "4.1.0+5-static", RubyBuilder::Mobile.extension_api(build)
    end
  end

  # Android's Ruby is a shared library, whose gems' extension folders
  # RubyGems names for the Ruby's version alone, as a desktop's.
  def test_the_extension_api_of_a_shared_ruby_is_its_rbconfigs_ruby_version_alone
    Dir.mktmpdir do |build|
      File.write(File.join(build, "rbconfig.rb"), %(  CONFIG["ENABLE_SHARED"] = "yes"\n  CONFIG["ruby_version"] = "4.1.0+5"\n))
      assert_equal "4.1.0+5", RubyBuilder::Mobile.extension_api(build)
    end
  end

  def test_dearmor_decodes_ascii_armor_and_checks_its_crc
    armored = "-----BEGIN PGP ARMORED FILE-----\nComment: Use \"gpg --dearmor\" for unpacking\n\n" \
      "T3V0Zml0\n=3xhw\n-----END PGP ARMORED FILE-----\n"

    assert_equal "Outfit", RubyBuilder::Armor.dearmor(armored)
    assert_equal "Outfit", RubyBuilder::Armor.dearmor(armored.gsub("\n", "\r\n"))
    error = assert_raises(RuntimeError) { RubyBuilder::Armor.dearmor(armored.sub("T3V0Zml0", "T3V0Zmlm")) }
    assert_equal "the armor's CRC-24 does not match its data", error.message
    assert_raises(RuntimeError) { RubyBuilder::Armor.dearmor("not armor") }
  end

  def test_the_runtimes_folder_is_named_for_its_platform_alone
    linux = builder("aarch64-linux")
    assert_equal "ruby-arm64_linux", linux.top
    assert_equal "ruby-#{linux.ruby_version}.arm64_linux.tar.gz", File.basename(linux.archive_path)
  end

  # A macOS or Linux ruby is compiled with the C compiler CC names, or
  # else with the platform's own: clang on macOS, cc on Linux.
  def test_the_c_compiler_is_ccs_or_else_the_platforms_own
    assert_equal "clang", builder("arm64-darwin").cc({})
    assert_equal "cc", builder("x86_64-linux-musl").cc({})
    assert_equal "gcc", builder("x86_64-linux").cc({ "CC" => "gcc" })
  end

  def test_a_unix_runtime_builds_only_on_its_own_platform
    darwin = Outfit::Platform.find("arm64-darwin")
    linux = Outfit::Platform.find("x86_64-linux")

    error = assert_raises(RuntimeError) { RubyBuilder.new(platform: darwin, host: linux).call }
    assert_equal "arm64-darwin rubies build on arm64-darwin only; this is x86_64-linux", error.message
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

  # Commands that also reads inputs/sources.yml and answers a download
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
  # sources that the platform's series of Outfit's patches to each
  # changes, as each patch's diff has them, so that git applies each
  # series as it does to the pinned source, and that stop at Ruby's
  # configure. Ruby's source holds, besides, a line the musl recipe
  # reads. With +openssl+ false, OpenSSL's source holds none of the lines
  # its series changes.
  class UnpackedMusl < Pinned
    Configured = Class.new(StandardError)

    def opt_in? = false

    def initialize(sources, openssl: true)
      super(sources)
      @openssl = openssl
    end

    def run(*command, chdir: nil, **)
      super
      raise Configured if command.include?("./configure") && chdir.to_s.end_with?("ruby")

      folder = command[command.index("-C") + 1] if command.first == "tar"
      write(folder) if folder
    end

    private def write(folder)
      if folder.end_with?("openssl")
        version = sources.dig("musl-ruby", "openssl", "version")
        PatchedSource.write(folder, File.join(RubyBuilder::Patches::OPENSSL, version[/\A\d+\.\d+/]), "x86_64-linux-musl") if @openssl
      elsif folder.end_with?("ruby")
        PatchedSource.write(folder, File.join(RubyBuilder::Patches::FOLDER, sources.dig("ruby", "version")[/\A\d+\.\d+/]), "x86_64-linux-musl")
        File.write(File.join(folder, "thread.c"),
          "    if (threadptr_initialized(target_th) && target_th->has_dedicated_nt) {\n")
      end
    end
  end

  # The musl ruby is built from its source as Ruby wrote it, but for its
  # series of Outfit's patches: Thread#name= on a thread that has ended
  # crashed Ruby on musl until ruby/ruby 6fdd452087, which the pinned
  # snapshot of Ruby's master holds, and the recipe edits no line of it.
  def test_a_musl_ruby_is_built_from_its_source_unedited
    Dir.mktmpdir do |dir|
      commands = UnpackedMusl.new(YAML.safe_load_file(File.join(RubyBuilder::ROOT, "inputs", "sources.yml")))
      recipe = RubyBuilder::Musl.new(builder: commands, build_dir: dir)
      commands.define_singleton_method(:platform) { Outfit::Platform.find("x86_64-linux-musl") }

      assert_raises(UnpackedMusl::Configured) { recipe.__send__(:unpack_ruby) }
      assert_equal "    if (threadptr_initialized(target_th) && target_th->has_dedicated_nt) {\n",
        File.read(File.join(dir, "sources", "ruby", "thread.c"))
    end
  end

  # The musl ruby's OpenSSL is built from its source with the platform's
  # series of Outfit's patches to OpenSSL's source, and a source that
  # the series doesn't apply to stops the build before OpenSSL's
  # Configure, naming the patch.
  def test_a_musl_rubys_openssl_takes_its_series_of_outfits_patches
    sources = YAML.safe_load_file(File.join(RubyBuilder::ROOT, "inputs", "sources.yml"))
    version = Regexp.escape(sources.dig("musl-ruby", "openssl", "version"))
    Dir.mktmpdir do |dir|
      commands = UnpackedMusl.new(sources)
      commands.define_singleton_method(:platform) { Outfit::Platform.find("x86_64-linux-musl") }

      assert_raises(UnpackedMusl::Configured) { RubyBuilder::Musl.new(builder: commands, build_dir: dir).__send__(:unpack_ruby) }
      assert_includes File.read(File.join(dir, "sources", "openssl", "crypto", "x509", "x509_def.c")),
        %(        "/etc/ssl/certs/ca-certificates.crt",\n)
    end
    Dir.mktmpdir do |dir|
      commands = UnpackedMusl.new(sources, openssl: false)
      commands.define_singleton_method(:platform) { Outfit::Platform.find("x86_64-linux-musl") }

      error = assert_raises(RuntimeError) { RubyBuilder::Musl.new(builder: commands, build_dir: dir).__send__(:unpack_ruby) }
      assert_match(/\AOutfit's patches for x86_64-linux-musl do not apply to OpenSSL #{version}: /, error.message)
      refute(commands.ran.any? { |command| command.include?("./Configure") })
    end
  end

  # A musl ruby keeps the bundled gems its own Ruby's source bundles,
  # which a later snapshot of Ruby's master may add to, and not
  # inputs/sources.yml's list of those of the prebuilt Rubies.
  def test_a_musl_runtime_keeps_the_bundled_gems_of_the_source_it_built
    Dir.mktmpdir do |dir|
      gems = File.join(dir, "sources", "ruby", "gems")
      FileUtils.mkdir_p(gems)
      File.write(File.join(gems, "bundled_gems"), "# gem-name version-to-bundle repository-url\n" \
        "minitest 6.1.0 https://github.com/minitest/minitest\nnewer 1.0.0 https://github.com/ruby/newer\n\n")
      recipe = RubyBuilder::Musl.new(builder: builder("x86_64-linux-musl"), build_dir: dir)

      assert_equal %w[minitest newer], recipe.__send__(:bundled_gems)
    end
  end

  # Ruby's psych extension asks pkg-config for libyaml before it looks
  # where configure says, so Ruby is configured with pkg-config's path
  # naming only the libraries built for it: under jdx/ruby, which
  # puts its own lib/pkgconfig in PKG_CONFIG_PATH, a Mac's psych once
  # linked that Ruby's libyaml 0.2.5 in place of the pinned one.
  def test_ruby_is_configured_with_only_its_own_libraries_on_pkg_configs_path
    Dir.mktmpdir do |dir|
      commands = UnpackedMusl.new(YAML.safe_load_file(File.join(RubyBuilder::ROOT, "inputs", "sources.yml")))
      recipe = RubyBuilder::Musl.new(builder: commands, build_dir: dir)
      commands.define_singleton_method(:platform) { Outfit::Platform.find("x86_64-linux-musl") }

      assert_raises(UnpackedMusl::Configured) { recipe.__send__(:unpack_ruby) }
      env, configure = commands.ran.last
      assert_equal "./configure", configure
      assert_equal File.join(dir, "deps", "lib", "pkgconfig"), env.fetch("PKG_CONFIG_PATH")
    end
  end

  # A glibc ruby's every ELF file is held to the platform's glibc
  # floor, the programs the builder compiles as much as the Ruby's own
  # extensions, so a build machine's newer glibc cannot raise it unseen.
  def test_a_glibc_runtime_names_each_file_that_needs_a_newer_glibc_than_its_floor
    Dir.mktmpdir do |stage|
      {
        "lib/libruby.so.4.1.0" => Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.34]),
        "bin/ruby" => Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.2.5 GLIBC_2.34 GLIBC_2.17]),
        "lib/libcrypt.so.2" => Binaries.elf(needed: %w[libc.so.6]),
        "lib/ruby/4.1.0+5/x86_64-linux/socket.so" => Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.2.5 GLIBC_2.41]),
        "lib/ruby/4.1.0+5/set.rb" => "class Set; end\n",
      }.each do |path, bytes|
        FileUtils.mkdir_p(File.dirname(File.join(stage, path)))
        File.binwrite(File.join(stage, path), bytes)
      end

      assert_equal ["bin/ruby (2.34)", "lib/libruby.so.4.1.0 (2.34)", "lib/ruby/4.1.0+5/x86_64-linux/socket.so (2.41)"],
        RubyBuilder::Linux.above_glibc_floor(stage, "2.17", readers: TestReaders.all)
      assert_equal ["lib/ruby/4.1.0+5/x86_64-linux/socket.so (2.41)"],
        RubyBuilder::Linux.above_glibc_floor(stage, "2.34", readers: TestReaders.all)
    end
  end

  # Answers getconf GNU_LIBC_VERSION as a computer with glibc +version+
  # does, for the ruby of +platform+.
  GlibcComputer = Struct.new(:platform, :version) do
    def capture(*command)
      raise "asked #{command.inspect}" unless command == %w[getconf GNU_LIBC_VERSION]

      "glibc #{version}\n"
    end
  end

  # A glibc ruby holds the start code of the glibc it is linked against,
  # so its build fails unless that glibc is the ruby's floor: on
  # aarch64-linux an older one holds start code without glibc's linking
  # exception, and a newer one files the floor check would catch anyway.
  def test_a_glibc_ruby_is_linked_against_the_glibc_of_its_floor
    Dir.mktmpdir do |stage|
      FileUtils.mkdir_p(File.join(stage, "bin"))
      File.binwrite(File.join(stage, "bin", "ruby"), Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.2.5 GLIBC_2.34 GLIBC_2.17]))
      platform = Outfit::Platform.find("aarch64-linux")

      assert_nil RubyBuilder::Linux.check_glibc(stage, "2.39", builder: GlibcComputer.new(platform, "2.39"), readers: TestReaders.all)
      error = assert_raises(RuntimeError) do
        RubyBuilder::Linux.check_glibc(stage, "2.39", builder: GlibcComputer.new(platform, "2.28"), readers: TestReaders.all)
      end
      assert_equal "aarch64-linux's ruby is built against glibc 2.28, and its floor is glibc 2.39", error.message
      error = assert_raises(RuntimeError) do
        RubyBuilder::Linux.check_glibc(stage, "2.28", builder: GlibcComputer.new(platform, "2.28"), readers: TestReaders.all)
      end
      assert_equal "these need a glibc newer than 2.28, the floor of aarch64-linux apps: bin/ruby (2.34)", error.message
    end
  end

  # Answers what a glibc ruby's build asks of its computer while it links
  # bin/ruby again (RubyBuilder::Linux#relink): the ruby's RbConfig, the
  # description each bin/ruby prints, rpm's version of glibc-devel; and
  # records each command it runs.
  class RelinkComputer
    attr_reader :platform, :ran, :sources
    attr_accessor :relinked

    def initialize(platform, opt_in: false, glibc: "2.28-1")
      @platform = Outfit::Platform.find(platform)
      @opt_in = opt_in
      @glibc = glibc
      @sources = { "glibc" => { "version" => "2.28-1" } }
      @ran = []
      @relinked = "ruby 4.0.1"
    end

    def opt_in? = @opt_in
    def cc = "gcc"

    def run(*command, chdir: nil)
      @ran << [*command, { chdir: }]
    end

    def capture(*command)
      case command
      in [%r{bin/ruby\z}, "-e", /RbConfig/] then "-L. -L/build/stage/lib -static-libgcc -Wl,-z,now -Wl,--no-as-needed\n-lrt -lrt -ldl -lm\n"
      in [%r{bin/ruby\z}, "-e", "print RUBY_DESCRIPTION"] then "ruby 4.0.1"
      in [/ruby-relinked\z/, "-e", "print RUBY_DESCRIPTION"] then relinked
      in ["rpm", "-q", "--queryformat", "%{VERSION}-%{RELEASE}", "glibc-devel"] then "#{@glibc}\n"
      end
    end
  end

  # What a glibc ruby's build does to the extensions it copied: strips each
  # one's debug information, and removes the RUNPATH of only those that
  # have one, since a RUNPATH of the build's folder would send a program to
  # a library outside the ruby.
  def test_a_glibc_ruby_removes_the_runpath_of_only_the_extensions_that_have_one
    Dir.mktmpdir do |dir|
      computer = RelinkComputer.new("x86_64-linux")
      computer.define_singleton_method(:capture) do |*command|
        case command
        in ["patchelf", "--print-rpath", file] then file.end_with?("openssl.so") ? "/build/deps/lib\n" : "\n"
        in %w[getconf GNU_LIBC_VERSION] then "glibc #{platform.glibc_minimum(opt_in: false)}\n"
        end
      end
      ruby = File.join(dir, "lib", "ruby", "4.1.0")
      %w[openssl.so zlib.so].each do |name|
        FileUtils.mkdir_p(ruby)
        File.write(File.join(ruby, name), "")
      end

      RubyBuilder::Linux.new(builder: computer, build_dir: dir).finish(dir)

      stripped = [File.join(ruby, "openssl.so"), File.join(ruby, "zlib.so")].map { |extension| ["strip", "--strip-debug", extension, { chdir: nil }] }
      assert_equal [*stripped, ["patchelf", "--remove-rpath", File.join(ruby, "openssl.so"), { chdir: nil }]], computer.ran
    end
  end

  # A glibc ruby gives the rest of bin/ruby's object code, main.o, and the
  # link that makes bin/ruby of it with the ruby's libruby, which the build
  # proves by linking it so and running what it made.
  def test_a_glibc_ruby_links_bin_ruby_again_from_its_object_code
    Dir.mktmpdir do |dir|
      computer = RelinkComputer.new("x86_64-linux")
      recipe = RubyBuilder::Linux.new(builder: computer, build_dir: dir)
      recipe.instance_variable_set(:@built, Built.new(File.join(dir, "built")))
      stage = File.join(dir, "stage")

      relink = recipe.relink(stage).fetch("bin/ruby")

      assert_equal [File.join(dir, "built", "sources", "ruby", "main.o")], relink.objects
      assert_equal %w[-pie -static-libgcc -Wl,-z,now -Wl,--no-as-needed], relink.flags
      assert_equal %w[-Llib -lruby -lrt -ldl -lm -Wl,--disable-new-dtags,-rpath,$ORIGIN/../lib], relink.libraries
      assert_equal [["gcc", *relink.flags, *relink.objects, *relink.libraries, "-o", "bin/ruby-relinked", { chdir: stage }]], computer.ran
      computer.relinked = "ruby 4.0.0"
      error = assert_raises(RuntimeError) { recipe.relink(stage) }
      assert_includes error.message, "printed \"ruby 4.0.0\", not \"ruby 4.0.1\""
    end
  end

  # A ruby that carries glibc's source holds the start code of the glibc
  # it is linked against, so its build fails unless the two are the same
  # build of glibc; a ruby that carries none asks nothing.
  def test_a_ruby_that_carries_glibcs_source_is_built_against_that_glibc
    map = { "components" => [{ "id" => "glibc", "platforms" => ["aarch64-linux"], "opt_in" => true, "source" => "glibc" }] }

    assert_nil RubyBuilder::Linux.check_glibc_source(RelinkComputer.new("aarch64-linux", opt_in: true), map:)
    assert_nil RubyBuilder::Linux.check_glibc_source(RelinkComputer.new("aarch64-linux", glibc: "2.39-1"), map:)
    error = assert_raises(RuntimeError) { RubyBuilder::Linux.check_glibc_source(RelinkComputer.new("aarch64-linux", opt_in: true, glibc: "2.28-2"), map:) }
    assert_equal "aarch64-linux opt-in ruby is built against glibc 2.28-2, and would carry the source of glibc 2.28-1", error.message
    default = { "components" => [{ "id" => "glibc", "platforms" => ["aarch64-linux"], "source" => "glibc" }] }
    error = assert_raises(RuntimeError) { RubyBuilder::Linux.check_glibc_source(RelinkComputer.new("aarch64-linux", glibc: "2.39-1"), map: default) }
    assert_equal "aarch64-linux ruby is built against glibc 2.39-1, and would carry the source of glibc 2.28-1", error.message
  end

  # The frameworks the link command among +commands+, the one with
  # -Wl,-pie, names.
  def frameworks_linked(commands)
    commands.find { |command| command.include?("-Wl,-pie") }.each_cons(2).select { |flag, _| flag == "-framework" }.map(&:last)
  end

  # A Windows ruby builds only on Windows of its own architecture,
  # where MSYS2's compilers run.
  def test_a_windows_runtime_builds_where_its_ruby_can_be_made
    linux = Outfit::Platform.find("x86_64-linux")

    %w[x64-mingw-ucrt aarch64-mingw-ucrt].each do |name|
      error = assert_raises(RuntimeError) { RubyBuilder.new(platform: Outfit::Platform.find(name), host: linux).call }
      assert_equal "#{name} rubies build on #{name} only; this is x86_64-linux", error.message
    end
  end

  # A Ruby names a preview or a development build only in the
  # RUBY_DESCRIPTION it compiles into its program or library (version.h
  # and version.c), so the build reads it there, in every ruby's
  # layout, as far as the platform's name, which differs between an iOS
  # ruby's slices and an Android ruby's ABIs, and writes it into
  # the ruby, for whoever reads it (Outfit::RubyContents).
  def test_the_runtimes_ruby_description_is_read_from_its_ruby_and_written_beside_it
    preview = "ruby 4.1.0preview1 (2026-10-11 master 2d08b5f42f)"
    library = -> (description) { "\x7FELF\0#{description}\0ruby: %s\0".b }
    stages = {
      preview => { "lib/libruby.so.4.1.0" => library.call("#{preview} [x86_64-linux]"), "lib/ruby/4.1.0+5/set.rb" => "" },
      "ruby 4.1.0dev (2026-11-10 master 0e25874222)" => {
        "bin/x64-ucrt-ruby410.dll" => library.call("ruby 4.1.0dev (2026-11-10 master 0e25874222) [x64-mingw-ucrt]\0ruby 4.1.0dev (2026-11-10 masterster 0e25874222)"),
        "bin/ruby.exe" => "MZ",
      },
      "#{preview} (iOS)" => %w[ios-arm64 ios-arm64-simulator].to_h { |slice| ["OutfittedRuby.xcframework/#{slice}/OutfittedRuby.framework/OutfittedRuby", library.call("#{preview} [arm64-darwin]")] },
    }
    stages.each do |expected, files|
      Dir.mktmpdir do |stage|
        files.each { |path, bytes| FileUtils.mkdir_p(File.dirname(File.join(stage, path))) && File.binwrite(File.join(stage, path), bytes) }

        RubyBuilder::RubyDescription.write(stage)

        assert_equal "#{expected.delete_suffix(' (iOS)')}\n", File.read(File.join(stage, Outfit::RubyContents::DESCRIPTION))
      end
    end
  end

  # A ruby whose Ruby names no version, or two, is not built.
  def test_a_runtime_whose_ruby_names_no_one_description_is_refused
    Dir.mktmpdir do |stage|
      FileUtils.mkdir_p(File.join(stage, "lib"))
      File.binwrite(File.join(stage, "lib", "libruby.so.4.1.0"), "\x7FELF\0".b)
      error = assert_raises(RuntimeError) { RubyBuilder::RubyDescription.read(stage) }
      assert_equal "#{stage} holds no Ruby whose RUBY_DESCRIPTION names it", error.message

      FileUtils.mkdir_p(File.join(stage, "OutfittedRuby.xcframework", "ios-arm64", "OutfittedRuby.framework"))
      File.binwrite(File.join(stage, "lib", "libruby.so.4.1.0"), "ruby 4.1.0preview1 (2026-10-11 master 2d08b5f42f) [arm64-darwin]\0")
      File.binwrite(File.join(stage, "OutfittedRuby.xcframework", "ios-arm64", "OutfittedRuby.framework", "OutfittedRuby"), "ruby 4.0.1 (2026-12-25 revision 0123456789) [arm64-darwin]\0")
      error = assert_raises(RuntimeError) { RubyBuilder::RubyDescription.read(stage) }
      assert_equal "#{stage} holds Rubies that describe themselves differently: ruby 4.0.1 (2026-12-25 revision 0123456789); " \
        "ruby 4.1.0preview1 (2026-10-11 master 2d08b5f42f)", error.message
    end
  end
end
