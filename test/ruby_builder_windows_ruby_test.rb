# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "../tasks/ruby_builder"

# The parts of a Windows ruby whose Ruby is built from source that
# need no Windows (RubyBuilder::WindowsRuby and what it shares with the
# Windows recipe).
class RubyBuilderWindowsRubyTest < Minitest::Test
  SOURCES = YAML.safe_load_file(File.join(RubyBuilder::ROOT, "inputs", "sources.yml"))

  # Records the commands it is asked to run, answers a download with its
  # file name, and finds every tool on PATH by its own name.
  class Builder
    attr_reader :ran, :sources

    def initialize(sources = SOURCES, platform: "x64-mingw-ucrt", opt_in: false)
      @opt_in = opt_in
      @sources = sources
      @platform = Outfit::Platform.find(platform)
      @ran = []
    end

    attr_reader :platform

    def opt_in? = @opt_in
    def fetch(url, _sha256) = File.basename(url)
    def which(*tools) = tools.first
    def path(file) = file

    def run(*command, **options)
      command.shift if command.first.is_a?(Hash)
      @ran << command
      into = command.find { |argument| argument.match?(/\A-o./) }
      FileUtils.mkdir_p(File.join(into.delete_prefix("-o"), "llvm-mingw-ucrt-x86_64", "bin")) if into
      options
    end
  end

  def make_files(root, files)
    files.each do |file|
      FileUtils.mkdir_p(File.dirname(File.join(root, file)))
      FileUtils.touch(File.join(root, file))
    end
  end

  def windows_ruby(dir, builder = Builder.new)
    RubyBuilder::WindowsRuby.new(builder:, build_dir: dir, readers: nil)
  end

  # The Ruby is built with its platform's series of Outfit's patches,
  # which keep a script's name and Ruby's $LOAD_PATH in UTF-8 and link
  # openssl.so with Winsock before Ruby's library.
  def test_the_ruby_is_built_with_its_platforms_patches
    Dir.mktmpdir do |dir|
      given = nil
      windows_ruby = windows_ruby(dir)
      windows_ruby.instance_variable_get(:@msys2).define_singleton_method(:install) { nil }
      windows_ruby.define_singleton_method(:strip_debug) { |_prefix| nil }
      windows_ruby.define_singleton_method(:check_imports) { |_prefix| nil }
      build = RubyBuilder::RubyBuild
      build.define_singleton_method(:new) do |**options|
        given = options
        Struct.new(:call).new("prefix")
      end

      begin
        assert_equal "prefix", windows_ruby.tree
      ensure
        build.singleton_class.remove_method(:new)
      end

      assert_equal windows_ruby.__send__(:platform), given.fetch(:series)
    end
  end

  # The pins with no Rust for a Windows ruby, as a caller of rubies.yml
  # may have them, and with one for each.
  WITHOUT_RUST = SOURCES.merge("ruby-build" => { "rust" => { "platforms" => {} } }).freeze
  WITH_RUST = SOURCES.merge(
    "ruby-build" => {
      "rust" => {
        "platforms" => %w[x64-mingw-ucrt aarch64-mingw-ucrt].to_h do |platform|
          [platform, %w[rustc rust-std].to_h { |name| [name, { "url" => "https://example.test/#{name}.tar.xz", "sha256" => "0" * 64 }] }]
        end,
      },
    },
  ).freeze

  # The options RubyBuild is given for +platform+, built from +sources+,
  # with its build stubbed.
  def build_options(platform, sources: WITHOUT_RUST, opt_in: false)
    Dir.mktmpdir do |dir|
      given = nil
      windows_ruby = windows_ruby(dir, Builder.new(sources, platform:, opt_in:))
      if opt_in
        gmp = Struct.new(:prefix) { def build = nil; def install(_) = nil }.new("C:/gmp")
        windows_ruby.define_singleton_method(:gmp) { gmp }
        windows_ruby.define_singleton_method(:forget_libraries) { |_prefix| nil }
      end
      windows_ruby.instance_variable_get(:@msys2).define_singleton_method(:install) { nil }
      windows_ruby.define_singleton_method(:strip_debug) { |_prefix| nil }
      windows_ruby.define_singleton_method(:check_imports) { |_prefix| nil }
      build = RubyBuilder::RubyBuild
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

  # Ruby's build runs miniruby.exe, which loads GMP's DLL where the Ruby
  # links GMP, and MSYS2's folders hold a copy only where its compiler
  # depends on one, as UCRT64's GCC does and CLANGARM64's clang doesn't.
  def test_an_opt_in_rubys_build_finds_the_gmp_it_built
    %w[x64-mingw-ucrt aarch64-mingw-ucrt].each do |platform|
      assert_equal File.join("C:/gmp", "bin"), build_options(platform, opt_in: true).fetch(:env).fetch("PATH")
      assert_empty build_options(platform).fetch(:env)
    end
  end

  # A gem that builds a library from source for the Ruby's host, as
  # nokogiri does libiconv and libxml2 through mini_portile, reads
  # host_alias, and host when host_alias is empty, from rbconfig.rb
  # (nokogiri's extconf.rb, line 455 at 1.19.7). A Ruby configured with no
  # target has an empty host_alias and the host x64-w64-mingw32, a
  # triplet that no config.sub accepts; with the MSYS2's, as RubyInstaller
  # configures its Ruby, host_alias is the triplet.
  def test_the_ruby_is_configured_for_the_msys2_triplet_so_a_gem_builds_for_it
    assert_includes build_options("x64-mingw-ucrt").fetch(:options), "--target=x86_64-w64-mingw32"
    assert_includes build_options("aarch64-mingw-ucrt").fetch(:options), "--target=aarch64-w64-mingw32"
  end

  # A Ruby is built with YJIT, and never with ZJIT, whose Rust doesn't
  # compile for Windows, where the pins give a Rust for its platform.
  def test_the_ruby_is_built_with_yjit_alone_where_the_pins_give_a_rust
    %w[x64-mingw-ucrt aarch64-mingw-ucrt].each do |platform|
      assert_equal ["--enable-yjit"], build_options(platform, sources: WITH_RUST).fetch(:options).grep(/jit/), platform
      assert_empty build_options(platform).fetch(:options).grep(/jit/), platform
    end
  end

  # Rust and its standard library are installed with their own installers,
  # in the MSYS2. Rust's folder holds DLLs of the names of GCC's, which
  # cc1.exe would load in place of its own from a folder ahead of MSYS2's
  # on PATH.
  def test_rust_is_installed_from_its_pins_and_found_after_msys2s_programs
    Dir.mktmpdir do |dir|
      builder = EnvironmentBuilder.new(WITH_RUST)
      windows_ruby = windows_ruby(dir, builder)

      windows_ruby.__send__(:install_rust)
      windows_ruby.instance_variable_get(:@msys2).run("rustc", "--version", chdir: dir)

      *installs, last = builder.runs
      install = ["sh", "install.sh", "--prefix=#{RubyBuilder::Msys2.new(builder:, build_dir: dir).path(File.join(dir, 'rust'))}"]
      assert_equal [%w[tar -xJf rustc.tar.xz], install, %w[tar -xJf rust-std.tar.xz], install], installs.map { |run| run.fetch(:command)[5, 3] }
      folders = last.fetch(:env).fetch("PATH").split(File::PATH_SEPARATOR)
      assert_equal File.join(dir, "msys64", "ucrt64", "bin"), folders.first
      assert_equal File.join(dir, "rust", "bin"), folders.last
    end
  end

  # On ARM64, clang takes the flag for LLVM's libunwind, which YJIT's Rust
  # calls, and which a program that embeds the ruby would otherwise have to
  # ship as a DLL.
  def test_each_windows_ruby_links_its_compilers_runtime_statically
    %w[x64-mingw-ucrt aarch64-mingw-ucrt].each do |platform|
      assert_equal "-static-libgcc -Wl,--dynamicbase,--high-entropy-va,--nxcompat", build_options(platform).fetch(:ldflags), platform
    end
  end

  # The build of each Windows ruby runs its ruby.exe as a computer without
  # MSYS2 runs it, to show that YJIT compiles where the ruby holds it.
  def test_each_windows_ruby_shows_yjit_compile_where_the_pins_give_a_rust
    { WITH_RUST => [RubyBuilder::Yjit::ENABLING, RubyBuilder::Yjit::ENABLED], WITHOUT_RUST => [RubyBuilder::Yjit::ABSENT] }.each do |sources, scripts|
      builder = EnvironmentBuilder.new(sources)

      capture_io { windows_ruby("/b", builder).check_yjit("/b/stage") }

      assert_equal scripts, builder.runs.map { |run| run.fetch(:command).last }
      assert_equal ["/b/stage/bin/ruby.exe"], builder.runs.map { |run| run.fetch(:command).first }.uniq
      outside = RubyBuilder::MiniatureExtension.environment
      assert_equal ["/b/stage/bin", outside.fetch("PATH")].join(File::PATH_SEPARATOR), builder.runs.first.fetch(:env).fetch("PATH")
    end
  end

  # mkmf compiles and links a gem's C++ with rbconfig.rb's CXX, which
  # configure would take to be GCC's C driver on x64
  # (RubyBuilder::WindowsRuby::CXX_OPTIONS).
  def test_the_x64_ruby_compiles_cxx_with_gccs_cxx_driver
    assert_includes build_options("x64-mingw-ucrt").fetch(:options), "CXX=g++"
    refute(build_options("aarch64-mingw-ucrt").fetch(:options).any? { |option| option.start_with?("CXX=") })
  end

  # Records each command it is asked to run with its environment, as
  # Builder records the commands alone.
  class EnvironmentBuilder < Builder
    attr_reader :runs

    def run(*command, **options)
      (@runs ||= []) << { env: command.first.is_a?(Hash) ? command.first : {}, command: command.drop_while { |part| part.is_a?(Hash) } }
      super
    end
  end

  # The build of each Windows ruby compiles a C++ extension against it
  # with mkmf, in the MSYS2 that built its Ruby, and loads it with
  # nothing of MSYS2 on PATH, as a computer without MSYS2 loads it: on x64
  # with GCC's C++ runtime linked in, since that ruby holds no C++ runtime
  # DLL, and on ARM64 with LLVM's, which the ruby holds.
  def test_each_windows_ruby_compiles_and_loads_a_cxx_extension_without_msys2
    {
      "x64-mingw-ucrt" => ["--with-ldflags=-static-libgcc -Wl,-Bstatic -lstdc++ -lwinpthread -Wl,-Bdynamic"],
      "aarch64-mingw-ucrt" => [],
    }.each do |platform, options|
      Dir.mktmpdir do |dir|
        builder = EnvironmentBuilder.new(platform:)
        msys2 = RubyBuilder::Msys2.new(builder:, build_dir: dir)
        folder = File.join(dir, "cxx-extension")
        stage = File.join(dir, "stage")
        ruby = File.join(stage, "bin", "ruby.exe")

        RubyBuilder::CxxExtension.new(builder:, runner: msys2, folder:).check(stage)

        extconf, make, use = builder.runs
        assert_equal [msys2.path(ruby), "extconf.rb", *options], extconf.fetch(:command).drop(5), platform
        assert_equal msys2.path(folder), extconf.fetch(:command)[4]
        assert_equal ["make"], make.fetch(:command).drop(5)
        assert_equal [ruby, "-I", ".", "-e", RubyBuilder::CxxExtension::USE], use.fetch(:command)
        assert_equal RubyBuilder::MiniatureExtension.environment, use.fetch(:env)
        assert_includes File.read(File.join(folder, "median.cpp")), "values.at("
        assert_includes File.read(File.join(folder, "extconf.rb")), %(create_makefile("median"))
      end
    end
  end

  # A miniature extension loads with PATH holding only Windows' own
  # folders, and none of the variables that would point the ruby
  # elsewhere.
  def test_a_miniature_extension_loads_in_an_environment_without_msys2
    environment = RubyBuilder::MiniatureExtension.environment("C:/Windows")

    assert_equal ["C:/Windows/System32", "C:/Windows"].join(File::PATH_SEPARATOR), environment.fetch("PATH")
    assert_nil environment.fetch("RUBYOPT")
    assert_nil environment.fetch("RUBY_DLL_PATH")
  end

  # OpenSSL 3.5's Configure has no target for MinGW on ARM64, so that
  # build is given a target of Outfit's, in a configuration file Configure
  # reads, and x64 uses OpenSSL's own mingw64.
  def test_openssl_on_arm64_is_configured_with_a_target_of_outfits
    arm = build_options("aarch64-mingw-ucrt")
    config = RubyBuilder::WindowsRuby::OPENSSL_ARM64_CONFIG

    assert_equal "mingwarm64", arm.fetch(:openssl_target)
    assert_path_exists config
    assert_includes File.read(config), %("mingwarm64" =>)
    # MSYS2's programs read the file by its path in MSYS2's form (/d/a/...).
    assert(arm.fetch(:openssl_options).any? { |option| option.start_with?("--config=") && option.end_with?("/inputs/openssl/mingwarm64.conf") })
    assert_includes arm.fetch(:openssl_options), "no-asm"
    assert_equal "mingw64", build_options("x64-mingw-ucrt").fetch(:openssl_target)
    assert_empty build_options("x64-mingw-ucrt").fetch(:openssl_options)
  end

  # OpenSSL's Configure takes the target, then the options the build was
  # given, before the options of how Ruby is built.
  def test_the_openssl_configure_command_takes_the_options_the_build_is_given
    Dir.mktmpdir do |dir|
      builder = Builder.new
      pins = { "openssl" => { "url" => "https://example.com/openssl.tar.gz", "sha256" => "0" * 64 } }
      build = RubyBuilder::RubyBuild.new(builder:, build_dir: dir, pins:, openssl_target: "mingwarm64",
        openssl_options: %w[no-asm --config=/mingwarm64.conf], library: RubyBuilder::RubyBuild::Shared)

      build.__send__(:build_openssl, File.join(dir, "deps"))

      configure = builder.ran.find { |command| command.first == "./Configure" }
      assert_equal %w[./Configure mingwarm64 no-shared no-tests no-apps no-docs no-module no-asm --config=/mingwarm64.conf], configure.first(9)
    end
  end

  # A gem compiled against MSYS2's zlib or libffi finds the DLL it imports
  # in bin, beside ruby.exe, the folder where Windows looks first for the
  # DLLs of an extension ruby.exe loads; the DLL comes from the MSYS2 that
  # built the Ruby.
  def test_the_dlls_gems_compiled_against_msys2_import_come_from_its_msys2
    Dir.mktmpdir do |dir|
      bin = File.join(dir, "msys64", "ucrt64", "bin")
      FileUtils.mkdir_p(bin)
      RubyBuilder::WindowsRuby::GEM_DLLS.each { |name| File.write(File.join(bin, name), "MZ #{name}") }
      ruby = File.join(dir, "ruby")

      windows_ruby(dir).add_dlls(ruby)

      assert_equal %w[libffi-8.dll libz-1.dll], Dir.children(File.join(ruby, "bin")).sort
      assert_equal "MZ libz-1.dll", File.read(File.join(ruby, "bin", "libz-1.dll"))
    end
  end

  # A C++ extension that the CLANGARM64 MSYS2's clang++ compiles imports
  # LLVM's C++ runtime, which no Windows computer has, so the ARM64 ruby
  # holds it, from its MSYS2, beside ruby.exe, with the DLLs for gems.
  def test_the_arm64_ruby_holds_llvms_cxx_runtime_beside_ruby_exe
    Dir.mktmpdir do |dir|
      bin = File.join(dir, "msys64", "clangarm64", "bin")
      FileUtils.mkdir_p(bin)
      %w[libz-1.dll libffi-8.dll libc++.dll libunwind.dll].each { |name| File.write(File.join(bin, name), "MZ #{name}") }
      ruby = File.join(dir, "ruby")

      windows_ruby(dir, Builder.new(platform: "aarch64-mingw-ucrt")).add_dlls(ruby)

      assert_equal %w[libc++.dll libffi-8.dll libunwind.dll libz-1.dll], Dir.children(File.join(ruby, "bin")).sort
      assert_equal "MZ libc++.dll", File.read(File.join(ruby, "bin", "libc++.dll"))
    end
  end

  # The build of a Windows ruby compiles and loads a C++ extension, one
  # that imports the DLLs the ruby holds for gems, and one with 64-bit
  # lengths, against the finished ruby, and one against a copy of it in a
  # folder with a space in its path, each in a folder of the build's own.
  def test_the_build_checks_its_extensions_against_the_ruby
    Dir.mktmpdir do |dir|
      builder = MakingBuilder.new(platform: "aarch64-mingw-ucrt")
      ruby = File.join(dir, "stage", "bin", "ruby.exe")
      FileUtils.mkdir_p(File.dirname(ruby))
      copy = File.join(dir, "spaced-extension ruby", "stage", "bin", "ruby.exe")

      RubyBuilder::WindowsRuby.new(builder:, build_dir: dir, readers: Readers.new(RubyBuilder::WindowsRuby::GEM_DLLS)).check_extensions(File.join(dir, "stage"))

      assert_path_exists File.join(dir, "cxx-extension", "median.cpp")
      assert_path_exists File.join(dir, "gem-dll-extension", "gem_dlls.c")
      assert_path_exists File.join(dir, "len-width-extension", "len_width.c")
      uses = [RubyBuilder::CxxExtension, RubyBuilder::GemDllExtension, RubyBuilder::LenWidthExtension].map { |extension| extension::USE }
      assert_equal uses.map { |use| [ruby, "-I", ".", "-e", use] }, builder.ran.select { |command| command.first == ruby }
      assert_equal [copy, "-I", ".", "-e", RubyBuilder::SpacedExtension::USE], builder.ran.last
    end
  end

  # A Windows ruby's tree with Ruby's headers and the import library of
  # its DLL, beside the import libraries of OpenSSL that gems link.
  def make_windows_ruby(stage, platform)
    make_files(stage, [
      "lib/ruby/4.1.0+5/rubygems.rb",
      "include/ruby-4.1.0+5/#{platform}/ruby/config.h",
      "lib/lib#{platform.sub('-mingw-ucrt', '').sub('aarch64', 'arm64')}-ucrt-ruby410.dll.a",
      "lib/libssl.dll.a",
      "lib/libcrypto.dll.a",
    ])
  end

  # The build of each Windows ruby compiles a program that embeds the
  # ruby with its MSYS2's C compiler, against the import library of
  # Ruby's DLL, and runs it as a computer without MSYS2 runs it, with
  # the ruby's bin, which holds the DLL, on PATH.
  def test_each_windows_ruby_compiles_and_runs_a_program_that_embeds_it_without_msys2
    { "x64-mingw-ucrt" => %w[gcc x64-ucrt-ruby410], "aarch64-mingw-ucrt" => %w[clang arm64-ucrt-ruby410] }.each do |platform, (cc, library)|
      Dir.mktmpdir do |dir|
        builder = EnvironmentBuilder.new(platform:)
        stage = File.join(dir, "stage")
        make_windows_ruby(stage, platform)
        folder = File.join(dir, "embedder")
        program = File.join(folder, "embedder.exe")

        windows_ruby(dir, builder).check_embedder(stage)

        compile, run = builder.runs
        compiled = [
          cc,
          *RubyBuilder::Embedder.include_options(stage),
          File.join(folder, "embedder.c"),
          "-L#{File.join(stage, 'lib')}",
          "-l#{library}",
          "-o",
          program,
        ]
        assert_equal compiled, compile.fetch(:command).drop(5), platform
        assert_equal [program, File.join(folder, "named.pem"), File.join(folder, "script.rb")], run.fetch(:command)
        outside = RubyBuilder::MiniatureExtension.environment
        assert_equal [File.join(stage, "bin"), outside.fetch("PATH")].join(File::PATH_SEPARATOR), run.fetch(:env).fetch("PATH")
        assert_nil run.fetch(:env).fetch("RUBYOPT")
      end
    end
  end

  # The build of each Windows ruby runs its ruby.exe as a computer without
  # MSYS2 runs it, with the ruby's bin on PATH, to show that its OpenSSL
  # takes the file in a variable first and the ruby's own file otherwise,
  # since Windows keeps none of the computer's files that the order names.
  def test_each_windows_ruby_shows_the_order_it_takes_ca_certificates_in
    Dir.mktmpdir do |dir|
      builder = EnvironmentBuilder.new(platform: "x64-mingw-ucrt")
      stage = File.join(dir, "stage")
      make_windows_ruby(stage, "x64-mingw-ucrt")
      order = RubyBuilder::CaOrder.new(File.join(dir, "ca-order"))

      windows_ruby(dir, builder).check_ca_order(stage)

      bundle = File.join(stage, "lib", "ruby", "4.1.0+5", "etc", "ssl", "cert.pem")
      expected = RubyBuilder::CaOrder::KINDS.map { |kind| order.launch(kind, bundle:, computer: false).last.unshift(File.join(stage, "bin", "ruby.exe")) }
      assert_equal expected, builder.runs.map { |run| run.fetch(:command) }
      outside = RubyBuilder::MiniatureExtension.environment
      assert_equal [File.join(stage, "bin"), outside.fetch("PATH")].join(File::PATH_SEPARATOR), builder.runs.first.fetch(:env).fetch("PATH")
      assert_equal File.read(File.join(dir, "ca-order", "script.rb")), RubyBuilder::CaOrder::SCRIPT
    end
  end

  # The program is checked last, once the ruby's tree holds everything
  # it ships.
  def test_a_windows_ruby_is_checked_after_its_extensions
    Dir.mktmpdir do |dir|
      steps = []
      built = Object.new
      built.define_singleton_method(:tree) { FileUtils.mkdir_p(File.join(dir, "tree")).first }
      built.define_singleton_method(:bundled_gems) { [] }
      %i[add_dlls add_gem_libraries check_extensions check_embedder check_ca_order check_gmp check_yjit].each { |step| built.define_singleton_method(step) { |_stage| steps << step } }
      recipe = RubyBuilder::Windows.new(builder: Builder.new, build_dir: dir)
      recipe.define_singleton_method(:toolchain) { dir }
      recipe.define_singleton_method(:readers) { nil }
      windows_ruby = RubyBuilder::WindowsRuby.singleton_class
      windows_ruby.define_method(:new) { |**| built }

      recipe.build(File.join(dir, "stage"))

      assert_equal %i[add_dlls add_gem_libraries check_extensions check_embedder check_ca_order check_gmp check_yjit], steps
    ensure
      windows_ruby.remove_method(:new)
    end
  end

  # Writes, for each make it is asked to run, the extension it would
  # build: gem_dlls.so, as a PE file.
  class MakingBuilder < Builder
    def run(*command, **options)
      chdir = options[:chdir]
      File.binwrite(File.join(chdir, "gem_dlls.so"), "MZ") if chdir && command.last == "make"
      super
    end
  end

  # Answers that every PE file it reads imports +needed+.
  Readers = Struct.new(:needed) do
    def read(_format, paths)
      binary = Outfit::Binary.new(format: :pe, needed:, rpaths: [], assemblies: [], macos_minimum: nil, glibc_minimum: nil,
        subsystem: 3, soname: nil, architectures: [])
      paths.to_h { |path| [path, binary] }
    end
  end

  # An extension compiled against MSYS2's zlib and libffi imports
  # libz-1.dll and libffi-8.dll, and the build loads it with nothing of
  # MSYS2 on PATH, so it finds them only where the ruby holds them.
  def test_each_windows_ruby_loads_an_extension_that_imports_its_dlls_for_gems_without_msys2
    %w[x64-mingw-ucrt aarch64-mingw-ucrt].each do |platform|
      Dir.mktmpdir do |dir|
        builder = MakingBuilder.new(platform:)
        msys2 = RubyBuilder::Msys2.new(builder:, build_dir: dir)
        folder = File.join(dir, "gem-dll-extension")
        stage = File.join(dir, "stage")
        ruby = File.join(stage, "bin", "ruby.exe")

        RubyBuilder::GemDllExtension.new(builder:, runner: msys2, folder:, readers: Readers.new(%w[x64-ucrt-ruby410.dll LIBZ-1.DLL libffi-8.dll])).check(stage)

        extconf, make, use = builder.ran
        assert_equal [msys2.path(ruby), "extconf.rb"], extconf.drop(5), platform
        assert_equal ["make"], make.drop(5)
        assert_equal [ruby, "-I", ".", "-e", RubyBuilder::GemDllExtension::USE], use
        assert_includes File.read(File.join(folder, "gem_dlls.c")), "zlibVersion()"
        assert_includes File.read(File.join(folder, "extconf.rb")), %(have_library("ffi", "ffi_get_version", "ffi.h"))
      end
    end
  end

  # An extension that doesn't import one of the DLLs, such as one that
  # linked libffi statically, would load whatever the ruby holds, so the
  # build fails before it loads it.
  def test_the_build_fails_when_the_extension_doesnt_import_a_dll_for_gems
    Dir.mktmpdir do |dir|
      builder = MakingBuilder.new
      msys2 = RubyBuilder::Msys2.new(builder:, build_dir: dir)
      extension = RubyBuilder::GemDllExtension.new(builder:, runner: msys2, folder: File.join(dir, "gem-dll-extension"),
        readers: Readers.new(%w[x64-ucrt-ruby410.dll libz-1.dll]))

      error = assert_raises(RuntimeError) { extension.check(File.join(dir, "stage")) }

      assert_equal "#{File.join(dir, 'gem-dll-extension', 'gem_dlls.so')} imports no libffi-8.dll, so loading it would prove nothing of it", error.message
      assert_equal 2, builder.ran.size
    end
  end

  # The extension is compiled with 64-bit lengths whatever the ruby's
  # headers say, as a gem published compiled is, so that it fails in a ruby
  # whose lengths are 32 bits.
  def test_the_extension_with_64_bit_lengths_is_compiled_as_a_published_gem_is
    Dir.mktmpdir do |dir|
      builder = EnvironmentBuilder.new
      msys2 = RubyBuilder::Msys2.new(builder:, build_dir: dir)
      ruby = File.join(dir, "stage", "bin", "ruby.exe")
      folder = File.join(dir, "len-width-extension")

      RubyBuilder::LenWidthExtension.new(builder:, runner: msys2, folder:).check(File.join(dir, "stage"))

      assert_equal [msys2.path(ruby), "extconf.rb"], builder.runs.first.fetch(:command).drop(5)
      assert_includes File.read(File.join(folder, "extconf.rb")), %($CPPFLAGS << " -DSIZEOF_RB_LEN_T=8")
      assert_includes File.read(File.join(folder, "len_width.c")), "rb_range_beg_len("
    end
  end

  # What the ruby runs with the extension fails on what an extension with
  # 64-bit lengths reads where a ruby wrote 32 bits: the upper half stays
  # as the extension left it.
  def test_a_ruby_that_gives_the_extension_wrong_lengths_fails
    Dir.mktmpdir do |dir|
      use = -> (found) do
        File.write(File.join(dir, "len_width.rb"), "def range_in(_range, _array) = #{found}")
        Open3.capture2e(RbConfig.ruby, "-I", dir, "-e", RubyBuilder::LenWidthExtension::USE)
      end

      assert_predicate use.call([43, 5]).last, :success?
      out, status = use.call([-4_294_967_253, -4_294_967_291])

      refute_predicate status, :success?
      assert_includes out, "got [-4294967253, -4294967291] from rb_range_beg_len, not [43, 5]"
    end
  end

  # OpenSSL's and libyaml's headers, static libraries, and pkg-config files
  # come with the Ruby, for gems to compile against, as the other
  # desktops' rubies hold them. A gem's extconf.rb that links -lcrypto
  # without asking pkg-config for the static link also needs the
  # libraries libcrypto.a needs on Windows, so libcrypto.pc lists them
  # beside its other libraries.
  def test_the_libraries_gems_compile_against_come_with_the_ruby
    Dir.mktmpdir do |dir|
      deps = File.join(dir, "ruby-build", "deps")
      make_files(deps, %w[include/openssl/ssl.h include/yaml.h lib/libyaml.a lib/libz.a include/zlib.h])
      File.binwrite(File.join(deps, "lib", "libcrypto.a"), "static crypto")
      File.binwrite(File.join(deps, "lib", "libssl.a"), "static ssl")
      FileUtils.mkdir_p(File.join(deps, "lib", "pkgconfig"))
      # As MSYS2's make wrote them: its spelling of the folder, and LF.
      msys2 = RubyBuilder::Msys2.new(builder: Builder.new, build_dir: dir).path(deps)
      File.binwrite(File.join(deps, "lib", "pkgconfig", "libcrypto.pc"),
        "prefix=#{msys2}\nlibdir=${prefix}/lib\nLibs: -L${libdir} -lcrypto\nLibs.private: -lws2_32 -lgdi32 -lcrypt32\n")
      File.binwrite(File.join(deps, "lib", "pkgconfig", "yaml-0.1.pc"), "prefix=#{msys2}\nLibs: -L${libdir} -lyaml\n")
      ruby = File.join(dir, "ruby")

      windows_ruby(dir).add_gem_libraries(ruby)

      assert_equal %w[include/openssl/ssl.h include/yaml.h lib/libcrypto.a lib/libcrypto.dll.a lib/libssl.a lib/libssl.dll.a lib/libyaml.a lib/pkgconfig/libcrypto.pc lib/pkgconfig/yaml-0.1.pc],
        Dir.glob("**/*", base: ruby).select { |path| File.file?(File.join(ruby, path)) }.sort
      assert_equal "prefix=${pcfiledir}/../..\nlibdir=${prefix}/lib\nLibs: -L${libdir} -lcrypto -lws2_32 -lgdi32 -lcrypt32\n" \
        "Libs.private: -lws2_32 -lgdi32 -lcrypt32\n", File.binread(File.join(ruby, "lib", "pkgconfig", "libcrypto.pc"))
      assert_equal "prefix=${pcfiledir}/../..\nLibs: -L${libdir} -lyaml\n", File.binread(File.join(ruby, "lib", "pkgconfig", "yaml-0.1.pc"))
      assert_equal ["static crypto", "static ssl"], %w[libcrypto.dll.a libssl.dll.a].map { |name| File.binread(File.join(ruby, "lib", name)) }
    end
  end

  # Ruby's configure records the libraries' folder in rbconfig.rb, and
  # mkmf reads it back for every gem's dir_config("openssl"), so a gem
  # would look in a folder only the building computer has. The Ruby that
  # is shipped forgets it, as the macOS and Linux Rubies do
  # (RubyArchive#relocate), and a folder it still names fails the build.
  def test_the_folder_of_the_libraries_is_forgotten_by_rbconfig
    Dir.mktmpdir do |dir|
      deps = File.join(dir, "ruby-build", "deps")
      rbconfig = File.join(dir, "prefix", "lib", "ruby", "4.1.0+5", "x64-mingw-ucrt", "rbconfig.rb")
      FileUtils.mkdir_p(File.dirname(rbconfig))
      File.binwrite(rbconfig, "  CONFIG[\"configure_args\"] = \" '--prefix=/x' '--with-openssl-dir=#{deps}' '--with-libyaml-dir=#{deps}' '--enable-shared'\"\r\n")

      windows_ruby(dir).__send__(:forget_libraries, File.join(dir, "prefix"))

      assert_equal "  CONFIG[\"configure_args\"] = \" '--prefix=/x' '--enable-shared'\"\r\n", File.binread(rbconfig)

      File.binwrite(rbconfig, "  CONFIG[\"configure_args\"] = \" '--with-openssl-dir=D:/elsewhere/deps'\"\n")
      error = assert_raises(RuntimeError) { windows_ruby(dir).__send__(:forget_libraries, File.join(dir, "prefix")) }
      assert_includes error.message, "'--with-openssl-dir=D:/elsewhere/deps'"
    end
  end

  # The ruby keeps the bundled gems the Ruby's own source lists, which
  # may be newer than the list in inputs/sources.yml.
  def test_the_bundled_gems_are_the_sources_own
    Dir.mktmpdir do |dir|
      list = File.join(dir, "ruby-build", "sources", "ruby", "gems", "bundled_gems")
      FileUtils.mkdir_p(File.dirname(list))
      File.write(list, "# a comment\nminitest 5.27.0 https://github.com/minitest/minitest\n\nwin32ole 1.9.3\n")

      assert_equal %w[minitest win32ole], windows_ruby(dir).bundled_gems
    end
  end

  # Ruby's DLL and every extension lose their debug information, by the
  # MSYS2's strip, in the prefix, where the paths are short.
  def test_the_debug_information_of_the_dll_and_the_extensions_is_stripped_in_the_prefix
    Dir.mktmpdir do |dir|
      prefix = File.join(dir, "prefix")
      make_files(prefix, %w[bin/x64-ucrt-ruby410.dll bin/ruby.exe lib/ruby/4.1.0/x64-mingw-ucrt/zlib.so lib/ruby/4.1.0/set.rb])
      builder = Builder.new

      windows_ruby(dir, builder).__send__(:strip_debug, prefix)

      assert_equal [["strip", "--strip-debug", "bin/x64-ucrt-ruby410.dll", "lib/ruby/4.1.0/x64-mingw-ucrt/zlib.so"]], builder.ran.map { |command| command.drop(5) }
    end
  end

  def test_the_files_of_a_ruby_that_import_only_dlls_windows_ships_pass_the_check
    Dir.mktmpdir do |prefix|
      %w[bin/x64-ucrt-ruby400.dll bin/ruby.exe].each do |path|
        FileUtils.mkdir_p(File.dirname(File.join(prefix, path)))
        File.binwrite(File.join(prefix, path), Binaries.pe(needed: %w[KERNEL32.dll]))
      end

      assert_nil RubyBuilder::WindowsRuby.new(builder: Builder.new, build_dir: prefix, readers: llvm).__send__(:check_imports, prefix)
    end
  end

  def test_a_ruby_with_a_file_that_imports_a_dll_windows_does_not_ship_is_refused_naming_it
    Dir.mktmpdir do |prefix|
      path = File.join(prefix, "lib", "ruby", "4.1.0", "x64-mingw-ucrt", "xml.so")
      FileUtils.mkdir_p(File.dirname(path))
      File.binwrite(path, Binaries.pe(needed: %w[x64-ucrt-ruby400.dll KERNEL32.dll api-ms-win-crt-heap-l1-1-0.dll libxml2-16.dll]))
      FileUtils.mkdir_p(File.join(prefix, "bin"))
      File.binwrite(File.join(prefix, "bin", "x64-ucrt-ruby400.dll"), Binaries.pe(needed: %w[KERNEL32.dll]))

      error = assert_raises(RuntimeError) { RubyBuilder::WindowsRuby.new(builder: Builder.new, build_dir: prefix, readers: llvm).__send__(:check_imports, prefix) }

      assert_equal "Ruby's files import DLLs Windows does not ship:\n#{path}: libxml2-16.dll", error.message
    end
  end

  def llvm
    Outfit::Binary::Readers.llvm(LlvmTools.for_this_computer.bin)
  end

  # A Ruby's DLL is told apart from the import libraries of OpenSSL by its
  # name, so a folder with none of them, or with two, names no Ruby.
  def test_a_folder_that_does_not_hold_one_import_library_of_rubys_dll_is_refused
    Dir.mktmpdir do |lib|
      make_files(lib, %w[libcrypto.dll.a])
      error = assert_raises(RuntimeError) { windows_ruby(lib).__send__(:ruby_library, lib) }
      assert_equal "#{lib} holds no one import library of Ruby's DLL: ", error.message

      make_files(lib, %w[libx64-ucrt-ruby410.dll.a libarm64-ucrt-ruby410.dll.a])
      error = assert_raises(RuntimeError) { windows_ruby(lib).__send__(:ruby_library, lib) }
      assert_match(/\A#{Regexp.escape(lib)} holds no one import library of Ruby's DLL: lib(?:arm64|x64)-ucrt-ruby410\.dll\.a, /, error.message)

      FileUtils.rm(File.join(lib, "libarm64-ucrt-ruby410.dll.a"))
      assert_equal "x64-ucrt-ruby410", windows_ruby(lib).__send__(:ruby_library, lib)
    end
  end

  # A tree whose OpenSSL has no pkg-config file or static libraries, as
  # one that holds none of the libraries gems link, is left as it is.
  def test_a_tree_with_no_openssl_libraries_to_fold_or_alias_is_left_as_it_is
    Dir.mktmpdir do |dir|
      ruby = File.join(dir, "ruby")
      FileUtils.mkdir_p(File.join(ruby, "lib"))

      windows_ruby(dir).add_gem_libraries(ruby)

      assert_empty Dir.children(File.join(ruby, "lib"))
    end
  end

  # Ruby's DLL and extensions may import Windows' own DLLs and each other,
  # in any case, and nothing else.
  def test_a_file_that_imports_a_dll_windows_does_not_ship_is_named
    binary = -> (needed) {
      Outfit::Binary.new(format: :pe, needed:, rpaths: [], assemblies: [], macos_minimum: nil, glibc_minimum: nil,
        subsystem: 3, soname: nil, architectures: [])
    }
    binaries = {
      "bin/x64-ucrt-ruby410.dll" => binary.call(%w[KERNEL32.dll api-ms-win-crt-runtime-l1-1-0.dll WS2_32.dll]),
      "lib/ruby/4.1.0+5/x64-mingw-ucrt/zlib.so" => binary.call(%w[X64-UCRT-RUBY410.DLL KERNEL32.dll]),
      "lib/ruby/4.1.0+5/x64-mingw-ucrt/openssl.so" => binary.call(%w[x64-ucrt-ruby410.dll libcrypto-3-x64.dll]),
    }

    assert_equal ["lib/ruby/4.1.0+5/x64-mingw-ucrt/openssl.so: libcrypto-3-x64.dll"], RubyBuilder::WindowsRuby.foreign_imports(binaries)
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
      builder.define_singleton_method(:host) { Outfit::Platform.find("x86_64-linux") }
      recipe = RubyBuilder::Windows.new(builder:, build_dir: dir)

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
      error = assert_raises(RuntimeError) { RubyBuilder.new(platform: Outfit::Platform.find("x64-mingw-ucrt")).extract_tar_zst("a.tar.zst", dir) }
      assert_equal "unpacking a.tar.zst needs zstd or 7-Zip's 7zz on PATH", error.message
    ensure
      ENV["PATH"] = before
    end
  end
end
