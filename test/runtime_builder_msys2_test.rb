# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/runtime_builder"

# A Windows runtime whose Ruby pin names no archive builds that Ruby
# from source, in an MSYS2 of its own unpacked from pinned, signed files
# (RuntimeBuilder::Msys2). CI's Windows Runtime jobs build real ones;
# these tests need no Windows.
class RuntimeBuilderMsys2Test < Minitest::Test
  SOURCES = YAML.safe_load_file(File.join(RuntimeBuilder::ROOT, "runtime", "sources.yml"))
  FINGERPRINT = SOURCES.dig("msys2", "base", "signature", "key", "fingerprint")

  # Records what the recipe asks of the builder, unpacks nothing but an
  # empty bash.exe where MSYS2's base archive keeps it, and has gpgv find
  # each signature valid, by the key +signer+ for the base archive.
  class Builder
    attr_reader :ran, :fetched, :verified
    attr_accessor :platform

    def initialize(sources, signer: FINGERPRINT)
      @sources = sources
      @signer = signer
      @ran = []
      @fetched = []
      @verified = []
    end

    attr_reader :sources

    def fetch(url, _sha256)
      @fetched << url
      File.join(Dir.tmpdir, File.basename(url))
    end

    def fetch_pin(pin)
      fetch(pin.fetch("url"), pin.fetch("sha256"))
    end

    def which(name)
      "/usr/bin/#{name}"
    end

    def capture(*command)
      @verified << File.basename(command.last)
      signer = command.last.include?("msys2-base") ? @signer : "5F944B027F7FE2091985AA2EFA11531AA0AA7F57"
      "[GNUPG:] VALIDSIG ABCDEF0123456789ABCDEF0123456789ABCDEF01 2026-11-20 1795208627 0 4 0 1 10 00 #{signer}\n"
    end

    def extract_tar_zst(archive, into, *)
      if archive.include?("msys2-base")
        FileUtils.mkdir_p(File.join(into, "msys64", "usr", "bin"))
        File.write(File.join(into, "msys64", "usr", "bin", "bash.exe"), "")
      elsif archive.include?("msys2-keyring")
        keyrings = File.join(into, "usr", "share", "pacman", "keyrings")
        FileUtils.mkdir_p(keyrings)
        File.write(File.join(keyrings, "msys2.gpg"), KEY)
      end
    end

    def run(*command, **)
      @ran << command
    end
  end

  # An ASCII-armored public key block, which the keyrings are made of.
  KEY = "-----BEGIN PGP PUBLIC KEY BLOCK-----\n\nAAAA\n-----END PGP PUBLIC KEY BLOCK-----\n"

  def msys2(dir, builder)
    builder.platform = Fledge::Platform.find("x64-mingw-ucrt")
    RuntimeBuilder::Msys2.new(builder:, build_dir: dir)
  end

  def with_key
    key = File.join(Dir.tmpdir, File.basename(SOURCES.dig("msys2", "base", "signature", "key", "url")))
    File.write(key, KEY)
    yield
  ensure
    FileUtils.rm_f(key)
  end

  # Every file of the environment is checked against its signature
  # before it is unpacked: the base archive's by the installer key's
  # fingerprint, and each package's by MSYS2's packagers' keyring.
  def test_install_checks_the_signature_of_the_base_and_every_package
    with_key do
      Dir.mktmpdir do |dir|
        builder = Builder.new(SOURCES)
        root = msys2(dir, builder).install

        packages = SOURCES.dig("msys2", "packages", "x64-mingw-ucrt").keys.map { |path| File.basename(path) }
        assert_equal File.join(dir, "msys64"), root
        assert_equal ["msys2-base-x86_64-#{SOURCES.dig('msys2', 'base', 'version')}.tar.zst", *packages], builder.verified
        assert_includes builder.fetched, "#{RuntimeBuilder::Msys2::MIRROR}#{SOURCES.dig('msys2', 'packages', 'x64-mingw-ucrt').keys.first}.sig"
      end
    end
  end

  def test_install_refuses_a_base_archive_another_key_signed
    with_key do
      Dir.mktmpdir do |dir|
        error = assert_raises(RuntimeError) { msys2(dir, Builder.new(SOURCES, signer: "0" * 40)).install }

        assert_match(/msys2-base-x86_64-\d+\.tar\.zst is not signed by #{FINGERPRINT}/o, error.message)
      end
    end
  end

  # A command runs through the environment's own bash, from the folder
  # it names in MSYS2's form, with only that MSYS2's programs and
  # Windows' System32 on PATH, and no compiler, flags, or Ruby settings
  # of the computer's.
  def test_run_runs_a_command_in_the_environment
    Dir.mktmpdir do |dir|
      builder = Builder.new(SOURCES)
      msys2(dir, builder).run({ "CFLAGS" => "-O2", "PATH" => "/rust/bin" }, "make", "-j2", chdir: "C:/work/zlib")

      env, bash, *rest = builder.ran.last
      assert_equal File.join(dir, "msys64", "usr", "bin", "bash.exe"), bash
      assert_equal ["-c", 'cd "$1" && shift && exec "$@"', "bash", "/c/work/zlib", "make", "-j2"], rest
      assert_equal "UCRT64", env.fetch("MSYSTEM")
      assert_equal "-O2", env.fetch("CFLAGS")
      assert_equal [nil, nil, nil], env.fetch_values("CC", "PKG_CONFIG_PATH", "RUBYOPT")
      assert_equal ["/rust/bin", File.join(dir, "msys64", "ucrt64", "bin")], env.fetch("PATH").split(File::PATH_SEPARATOR).first(2)
    end
  end

  def test_path_gives_msys2s_form_of_a_windows_path
    Dir.mktmpdir do |dir|
      paths = msys2(dir, Builder.new(SOURCES))

      assert_equal "/c/Users/runner/work", paths.path("C:/Users/runner/work")
      assert_equal "/d/a/Fledge", paths.path("D:\\a\\Fledge")
      assert_equal "/usr/bin", paths.path("/usr/bin")
    end
  end

  # Each environment has the packages of the DLLs a runtime takes from
  # it for gems compiled against MSYS2's libraries, and every pin a
  # signature.
  def test_each_environment_pins_the_packages_of_the_dlls_gems_import
    { "x64-mingw-ucrt" => "ucrt-x86_64", "aarch64-mingw-ucrt" => "clang-aarch64" }.each do |platform, prefix|
      packages = SOURCES.dig("msys2", "packages", platform)

      %w[zlib libffi].each { |name| assert(packages.keys.any? { |path| path.include?("/mingw-w64-#{prefix}-#{name}-") }, "#{platform}: #{name}") }
      packages.each_value { |pin| assert_match(/\A\h{64}\z/, pin.fetch("signature")) }
    end
  end

  # Such a runtime builds on Windows of its own architecture, where
  # MSYS2's compilers run; one whose Ruby is another project's archive
  # still cross-compiles where llvm-mingw is pinned for a Unix computer.
  def test_a_windows_runtime_whose_ruby_is_built_here_builds_on_windows_itself
    Dir.mktmpdir do |dir|
      sources = File.join(dir, "sources.yml")
      archive = { "url" => "https://example.com/rubyinstaller.7z", "sha256" => "0" * 64 }
      File.write(sources, YAML.dump(SOURCES.merge("ruby" => SOURCES.fetch("ruby").merge(
        "platforms" => SOURCES.dig("ruby", "platforms").merge("aarch64-mingw-ucrt" => archive),
      ))))
      built = RuntimeBuilder.new(platform: Fledge::Platform.find("x64-mingw-ucrt"), sources:)
      archived = RuntimeBuilder.new(platform: Fledge::Platform.find("aarch64-mingw-ucrt"), sources:)

      assert_equal ["x64-mingw-ucrt"], RuntimeBuilder::Windows.new(builder: built, build_dir: dir).hosts
      assert_equal %w[x86_64-linux aarch64-linux arm64-darwin], RuntimeBuilder::Windows.new(builder: archived, build_dir: dir).hosts
    end
  end

  # Each Windows platform's pin names no archive, so each builds its Ruby
  # on Windows of its own architecture.
  def test_each_windows_platform_builds_its_ruby_on_windows_of_its_own_architecture
    %w[x64-mingw-ucrt aarch64-mingw-ucrt].each do |name|
      builder = RuntimeBuilder.new(platform: Fledge::Platform.find(name))

      assert_equal [name], RuntimeBuilder::Windows.new(builder:, build_dir: "/work").hosts
    end
  end

  # Windows' Ruby is a DLL, which builds a Ruby of its own to run the
  # build, and keeps Windows' own extensions.
  def test_a_windows_ruby_is_configured_as_ruby_configures_mingw
    build = RuntimeBuilder::RubyBuild.new(builder: Builder.new(SOURCES), build_dir: "/work", pins: {}, edits: [], openssl_target: "mingw64",
      library: RuntimeBuilder::RubyBuild::Shared)
    options = build.configure_options("/prefix", "/deps")

    assert_includes options, "--enable-shared"
    assert_includes options, "--without-baseruby"
    assert_includes options, "--without-gmp"
    refute(options.any? { |option| option.match?(/--(?:disable-shared|enable-yjit|with-baseruby=|with-out-ext=|enable-load-relative)/) })
  end

  # Windows' OpenSSL reads its configuration and certificates from a
  # folder only an administrator can write to, never one under the
  # build's prefix or at a drive's root, which any user can make.
  def test_windows_openssl_compiles_in_an_administrators_folder
    shared = RuntimeBuilder::RubyBuild::Shared

    assert_empty shared.openssl
    assert_equal [
      "OPENSSLDIR=C:/Program Files/Common Files/SSL",
      "ENGINESDIR=C:/Program Files/Common Files/SSL/engines-3",
      "MODULESDIR=C:/Program Files/Common Files/SSL/ossl-modules",
], shared.openssl_make
    assert_empty RuntimeBuilder::RubyBuild::Static.openssl_make
  end

  # Windows' Ruby keeps its CA bundle where RubyInstaller's keeps one, and
  # its openssl.rb points OpenSSL there unless SSL_CERT_FILE names another
  # file, so an app finds its certificates with no folder of OpenSSL's own.
  def test_a_windows_ruby_reads_the_ca_bundle_it_carries
    Dir.mktmpdir do |prefix|
      lib = File.join(prefix, "lib", "ruby", "4.1.0+5")
      FileUtils.mkdir_p(lib)
      File.write(File.join(lib, "openssl.rb"), "require 'openssl.so'\n")
      certificates = RuntimeBuilder::WindowsRuby::Certificates

      certificates.edit_ruby(File.join(prefix, "lib", "ruby"))

      assert_equal File.join(lib, "etc", "ssl", "cert.pem"), certificates.bundle(prefix)
      assert_equal "ENV[\"PORTABLE_RUBY_SSL_CERT_FILE\"] = ENV[\"SSL_CERT_FILE\"] || " \
        "File.join(RbConfig::CONFIG[\"rubylibdir\"], \"etc\", \"ssl\", \"cert.pem\")\nrequire 'openssl.so'\n", File.read(File.join(lib, "openssl.rb"))
    end
  end
end
