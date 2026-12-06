# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/runtime_builder"

# The parts of a Windows runtime whose Ruby is built from source that
# need no Windows (RuntimeBuilder::WindowsRuby and what it shares with the
# Windows recipe); CI's Windows Runtime job builds the real one.
class RuntimeBuilderWindowsRubyTest < Minitest::Test
  SOURCES = YAML.safe_load_file(File.join(RuntimeBuilder::ROOT, "runtime", "sources.yml"))

  # Records the commands it is asked to run, answers a download with its
  # file name, and finds every tool on PATH by its own name.
  class Builder
    attr_reader :ran, :sources

    def initialize(sources = SOURCES, platform: "x64-mingw-ucrt")
      @sources = sources
      @platform = Fledge::Platform.find(platform)
      @ran = []
    end

    attr_reader :platform

    def fetch(url, _sha256) = File.basename(url)
    def which(*tools) = tools.first
    def path(file) = file

    def run(*command, **options)
      command.shift if command.first.is_a?(Hash)
      @ran << command
      into = command.find { |argument| argument.start_with?("-o") }
      FileUtils.mkdir_p(File.join(into.delete_prefix("-o"), "llvm-mingw-ucrt-x86_64", "bin")) if into
      options
    end
  end

  def windows_ruby(dir, builder = Builder.new)
    RuntimeBuilder::WindowsRuby.new(builder:, build_dir: dir, readers: nil)
  end

  # The Ruby is built with the edits of Ruby's source that keep a script's
  # name and Ruby's $LOAD_PATH in UTF-8, and each is one RubySource knows;
  # without them an app unpacked into a folder the console's code page
  # cannot hold fails to start.
  def test_the_ruby_is_built_with_the_edits_that_keep_utf8_paths
    Dir.mktmpdir do |dir|
      given = nil
      windows_ruby = windows_ruby(dir)
      windows_ruby.instance_variable_get(:@msys2).define_singleton_method(:install) { nil }
      windows_ruby.define_singleton_method(:strip_debug) { |_prefix| nil }
      windows_ruby.define_singleton_method(:check_imports) { |_prefix| nil }
      build = RuntimeBuilder::RubyBuild
      build.define_singleton_method(:new) do |**options|
        given = options
        Struct.new(:call).new("prefix")
      end

      begin
        assert_equal "prefix", windows_ruby.tree
      ensure
        build.singleton_class.remove_method(:new)
      end

      assert_equal %i[ruby_c_script_name ruby_c_load_path], given.fetch(:edits)
      assert_empty given.fetch(:edits) - RuntimeBuilder::RubySource::FILES.keys
    end
  end

  # The options RubyBuild is given for +platform+, with its build stubbed.
  def build_options(platform)
    Dir.mktmpdir do |dir|
      given = nil
      windows_ruby = windows_ruby(dir, Builder.new(platform:))
      windows_ruby.instance_variable_get(:@msys2).define_singleton_method(:install) { nil }
      windows_ruby.define_singleton_method(:strip_debug) { |_prefix| nil }
      windows_ruby.define_singleton_method(:check_imports) { |_prefix| nil }
      build = RuntimeBuilder::RubyBuild
      build.define_singleton_method(:new) do |**options|
        given = options
        Struct.new(:call).new("prefix")
      end

      begin
        windows_ruby.tree
      ensure
        build.singleton_class.remove_method(:new)
      end
      given
    end
  end

  # OpenSSL 3.5's Configure has no target for MinGW on ARM64, so that
  # build is given a target of Fledge's, in a configuration file Configure
  # reads, and x64 uses OpenSSL's own mingw64.
  def test_openssl_on_arm64_is_configured_with_a_target_of_fledges
    arm = build_options("aarch64-mingw-ucrt")
    config = RuntimeBuilder::WindowsRuby::OPENSSL_ARM64_CONFIG

    assert_equal "mingwarm64", arm.fetch(:openssl_target)
    assert_path_exists config
    assert_includes File.read(config), %("mingwarm64" =>)
    # MSYS2's programs read the file by its path in MSYS2's form (/d/a/...).
    assert(arm.fetch(:openssl_options).any? { |option| option.start_with?("--config=") && option.end_with?("/runtime/openssl/mingwarm64.conf") })
    assert_includes arm.fetch(:openssl_options), "no-asm"
    assert_equal "mingw64", build_options("x64-mingw-ucrt").fetch(:openssl_target)
    assert_empty build_options("x64-mingw-ucrt").fetch(:openssl_options)
  end

  # OpenSSL's Configure takes the target, then the options the build was
  # given, before the options of how Ruby is built.
  def test_the_openssl_configure_command_takes_the_options_the_build_is_given
    Dir.mktmpdir do |dir|
      builder = Builder.new
      certificates = Module.new { def self.edit_openssl(_source) = nil }
      pins = { "openssl" => { "url" => "https://example.com/openssl.tar.gz", "sha256" => "0" * 64 } }
      build = RuntimeBuilder::RubyBuild.new(builder:, build_dir: dir, pins:, edits: [], openssl_target: "mingwarm64",
        openssl_options: %w[no-asm --config=/mingwarm64.conf], certificates:, library: RuntimeBuilder::RubyBuild::Shared)

      build.__send__(:build_openssl, File.join(dir, "deps"))

      configure = builder.ran.find { |command| command.first == "./Configure" }
      assert_equal %w[./Configure mingwarm64 no-shared no-tests no-apps no-docs no-module no-asm --config=/mingwarm64.conf], configure.first(9)
    end
  end

  # A gem compiled against MSYS2's zlib or libffi finds the DLL it imports
  # in ruby_builtin_dlls, copied from the MSYS2 that built the Ruby.
  def test_the_dlls_gems_compiled_against_msys2_import_come_from_its_msys2
    Dir.mktmpdir do |dir|
      bin = File.join(dir, "msys64", "ucrt64", "bin")
      FileUtils.mkdir_p(bin)
      RuntimeBuilder::WindowsRuby::GEM_DLLS.each { |name| File.write(File.join(bin, name), "MZ #{name}") }
      ruby = File.join(dir, "ruby")

      windows_ruby(dir).add_dlls(ruby)

      assert_equal %w[libffi-8.dll libz-1.dll], Dir.children(File.join(ruby, "bin", "ruby_builtin_dlls")).sort
      assert_equal "MZ libz-1.dll", File.read(File.join(ruby, "bin", "ruby_builtin_dlls", "libz-1.dll"))
    end
  end

  # The runtime keeps the bundled gems the Ruby's own source lists, which
  # may be newer than the list in runtime/sources.yml.
  def test_the_bundled_gems_are_the_sources_own
    Dir.mktmpdir do |dir|
      list = File.join(dir, "ruby-build", "sources", "ruby", "gems", "bundled_gems")
      FileUtils.mkdir_p(File.dirname(list))
      File.write(list, "# a comment\nminitest 5.27.0 https://github.com/minitest/minitest\n\nwin32ole 1.9.3\n")

      assert_equal %w[minitest win32ole], windows_ruby(dir).bundled_gems
    end
  end

  # Ruby's DLL and extensions may import Windows' own DLLs and each other,
  # in any case, and nothing else.
  def test_a_file_that_imports_a_dll_windows_does_not_ship_is_named
    binary = -> (needed) {
      Fledge::Binary.new(format: :pe, needed:, rpaths: [], assemblies: [], macos_minimum: nil, glibc_minimum: nil,
        subsystem: 3, soname: nil, architectures: [])
    }
    binaries = {
      "bin/x64-ucrt-ruby410.dll" => binary.call(%w[KERNEL32.dll api-ms-win-crt-runtime-l1-1-0.dll WS2_32.dll]),
      "lib/ruby/4.1.0+5/x64-mingw-ucrt/zlib.so" => binary.call(%w[X64-UCRT-RUBY410.DLL KERNEL32.dll]),
      "lib/ruby/4.1.0+5/x64-mingw-ucrt/openssl.so" => binary.call(%w[x64-ucrt-ruby410.dll libcrypto-3-x64.dll]),
    }

    assert_equal ["lib/ruby/4.1.0+5/x64-mingw-ucrt/openssl.so: libcrypto-3-x64.dll"], RuntimeBuilder::WindowsRuby.foreign_imports(binaries)
  end

  # ruby-build pins a Rust for a platform whose Ruby builds ZJIT: none for
  # Windows means no JIT, and a pin installs rustc and its standard
  # library with their own installers, in the MSYS2.
  def test_rust_is_installed_only_where_ruby_build_pins_one
    Dir.mktmpdir do |dir|
      assert_nil windows_ruby(dir).__send__(:install_rust)

      rust = { "rustc" => { "url" => "https://example.com/rustc.tar.xz", "sha256" => "0" * 64 } }
      sources = SOURCES.merge("ruby-build" => SOURCES.fetch("ruby-build").merge("rust" => { "platforms" => { "x64-mingw-ucrt" => rust } }))
      builder = Builder.new(sources)

      assert_equal File.join(dir, "rust"), windows_ruby(dir, builder).__send__(:install_rust)
      commands = builder.ran.map { |command| command.drop(5) }
      assert_equal [["tar", "-xJf", "rustc.tar.xz"], ["sh", "install.sh", "--prefix=#{RuntimeBuilder::Msys2.new(builder:, build_dir: dir).path(File.join(dir, 'rust'))}"]],
        commands.map { |command| command.first(3) }
    end
  end

  # llvm-mingw's Windows release is a zip file with one top folder, which
  # becomes the toolchain's folder.
  def test_llvm_mingws_windows_zip_unpacks_as_the_toolchain
    Dir.mktmpdir do |dir|
      builder = Builder.new
      sources = SOURCES.merge("llvm-mingw" => {
"hosts" => {
"x86_64-linux" => {
"url" => "https://example.com/llvm-mingw-ucrt-x86_64.zip",
"sha256" => "0" * 64,
},
},
})
      builder.define_singleton_method(:sources) { sources }
      builder.define_singleton_method(:host) { Fledge::Platform.find("x86_64-linux") }
      recipe = RuntimeBuilder::Windows.new(builder:, build_dir: dir)

      toolchain = recipe.__send__(:unpack_toolchain)

      assert_equal File.join(dir, "llvm-mingw"), toolchain
      assert_path_exists File.join(toolchain, "bin")
      refute_path_exists "#{toolchain}.unpacked"
    end
  end

  def test_a_zstandard_tarball_needs_zstd_or_7zz
    Dir.mktmpdir do |dir|
      before = ENV.fetch("PATH", nil)
      ENV["PATH"] = dir
      error = assert_raises(RuntimeError) { RuntimeBuilder.new(platform: Fledge::Platform.find("x64-mingw-ucrt")).extract_tar_zst("a.tar.zst", dir) }
      assert_equal "unpacking a.tar.zst needs zstd or 7-Zip's 7zz on PATH", error.message
    ensure
      ENV["PATH"] = before
    end
  end
end
