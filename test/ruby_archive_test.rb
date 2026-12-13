# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/ca_bundles"
require_relative "support/ruby_source_pin"
require_relative "support/ruby_source_tarball"
require_relative "../tasks/ruby_archive"

class RubyArchiveTest < Minitest::Test
  SOURCES = YAML.safe_load_file(File.join(RubyBuilder::ROOT, "inputs", "sources.yml"))

  # Stands in for the builder, keeping the commands it would run and
  # answering a download with its file name.
  class Commands
    attr_reader :ran

    def initialize(opt_in: false)
      @ran = []
      @opt_in = opt_in
    end

    def opt_in? = @opt_in

    def sources
      SOURCES
    end

    def run(*command, **)
      @ran << command
    end

    def fetch(url, _sha256)
      File.basename(url)
    end

    def path(file) = file
  end

  def archive(platform, work, commands = Commands.new)
    RubyArchive.new(platform: Outfit::Platform.find(platform), work:, builder: commands)
  end

  # The archive's Ruby is built from Ruby's source pin, with the libraries
  # and certificates the musl rubies' Ruby takes.
  def test_ruby_builds_from_its_own_source_pin_and_musl_rubys_libraries
    pins = archive("x86_64-linux", "work").pins

    assert_equal SOURCES.fetch("ruby"), pins.fetch("ruby")
    %w[openssl libyaml libffi zlib ca-certificates].each { |name| assert_equal SOURCES.dig("musl-ruby", name), pins.fetch(name) }
    assert_equal SOURCES.dig("ruby", "version"), archive("arm64-darwin", "work").version
  end

  # The macOS and glibc Linux Rubies take their platform's series of
  # Outfit's patches, as every other platform's Ruby does.
  def test_ruby_takes_its_platforms_series_of_patches
    %w[x86_64-linux aarch64-linux arm64-darwin].each do |platform|
      assert_equal platform, archive(platform, "work").ruby_build([]).instance_variable_get(:@series)
    end
  end

  # Lota runs both JITs, so ZJIT is asked for and a build without it
  # fails; on glibc Linux, configure finds the libxcrypt built beside it.
  def test_glibc_ruby_configures_zjit_and_the_libxcrypt_it_links
    Dir.mktmpdir do |dir|
      build = archive("x86_64-linux", dir, Commands.new(opt_in: true)).ruby_build(["/xcrypt"])
      options = build.configure_options("/prefix", "/deps")

      assert_equal "/xcrypt/lib", build.instance_variable_get(:@env).fetch("LD_LIBRARY_PATH")
      assert_includes options, "--enable-shared"
      assert_includes options, "--enable-yjit"
      assert_includes options, "--enable-zjit"
      assert_includes options, "ac_cv_lib_z_uncompress=no"
      assert_includes options, "LIBS=-ldl"
      refute_includes archive("arm64-darwin", dir).ruby_build([]).configure_options("/prefix", "/deps"), "ac_cv_lib_z_uncompress=no"
      assert_includes options, "CPPFLAGS=-I/xcrypt/include"
      assert_includes options, "LDFLAGS=-L/xcrypt/lib -static-libgcc -Wl,-z,relro,-z,now,-z,noexecstack"
    end
  end

  # A glibc Linux default ruby holds no libxcrypt, whatever libcrypt the
  # computer that builds it has: its Ruby takes Ruby's own crypt(3), as
  # Windows' does.
  def test_a_glibc_ruby_without_libxcrypt_takes_rubys_own_crypt
    Dir.mktmpdir do |dir|
      without = archive("x86_64-linux", dir).ruby_build([]).configure_options("/prefix", "/deps")
      with = archive("x86_64-linux", dir, Commands.new(opt_in: true)).ruby_build(["/xcrypt"]).configure_options("/prefix", "/deps")
      mac = archive("arm64-darwin", dir).ruby_build([]).configure_options("/prefix", "/deps")

      assert_equal %w[ac_cv_lib_crypt_crypt=no ac_cv_func_crypt=no ac_cv_func_crypt_r=no], without.grep(/crypt/)
      assert_empty with.grep(/\Aac_cv_.*crypt/)
      assert_empty mac.grep(/crypt/)
    end
  end

  # bin/ruby finds libruby in lib/, and an opt-in ruby's libruby the
  # libcrypt beside it, by an RPATH, which LD_LIBRARY_PATH doesn't
  # override, whether or not the Ruby links libxcrypt.
  def test_a_glibc_rubys_programs_find_their_libraries_by_rpath
    Dir.mktmpdir do |prefix|
      FileUtils.mkdir_p(File.join(prefix, "lib"))
      FileUtils.touch(File.join(prefix, "lib", "libruby.so.4.1.0"))
      [[false, 1], [true, 2]].each do |opt_in, count|
        commands = Commands.new(opt_in:)
        archive("x86_64-linux", "work", commands).set_rpaths(prefix)

        assert_equal ["patchelf", "--force-rpath", "--set-rpath", "$ORIGIN/../lib", File.join(prefix, "bin", "ruby")], commands.ran.first
        assert_equal count, commands.ran.size
      end
    end
  end

  # An opt-in ruby's Ruby links GMP where the license map lists GMP for
  # it, from the prefix GMP's build makes, and configure looks for it
  # there; every other Ruby is configured without GMP.
  def test_an_opt_in_ruby_links_gmp_where_the_map_lists_it
    Dir.mktmpdir do |dir|
      linux = archive("x86_64-linux", dir, Commands.new(opt_in: true))
      gmp = File.join(linux.build_dir, "gmp-prefix")
      options = linux.ruby_build(linux.libraries).configure_options("/prefix", "/deps")

      assert_equal [linux.xcrypt, gmp], linux.libraries
      assert_includes linux.outputs, "gmp-prefix"
      refute_includes options, "--without-gmp"
      assert_includes options, "CPPFLAGS=-I#{linux.xcrypt}/include -I#{gmp}/include"
      [archive("x86_64-linux", dir), archive("arm64-darwin", dir), archive("aarch64-linux", dir, Commands.new(opt_in: true))].each do |without|
        refute_includes without.outputs, "gmp-prefix"
        assert_includes without.ruby_build(without.libraries).configure_options("/prefix", "/deps"), "--without-gmp"
      end
    end
  end

  # The Ruby names GMP's pinned version as Integer::GMP_VERSION where it
  # links GMP, and has no such constant where it doesn't: configure
  # leaves GMP out, and says nothing, when it can't link it.
  def test_the_build_fails_unless_ruby_uses_gmp_where_it_links_it
    answers = Class.new(Commands) do
      attr_accessor :answer

      def capture(*) = answer
    end
    opt_in = answers.new(opt_in: true)
    default = answers.new
    linux = archive("x86_64-linux", "work", opt_in)

    opt_in.answer = "GMP #{SOURCES.dig('gmp', 'version')}"
    linux.check_gmp("bin/ruby")
    opt_in.answer = "none"
    error = assert_raises(RuntimeError) { linux.check_gmp("bin/ruby") }
    assert_equal "bin/ruby has none for Integer::GMP_VERSION, not GMP #{SOURCES.dig('gmp', 'version')}", error.message
    default.answer = "none"
    archive("x86_64-linux", "work", default).check_gmp("bin/ruby")
    default.answer = "GMP #{SOURCES.dig('gmp', 'version')}"
    assert_raises(RuntimeError) { archive("x86_64-linux", "work", default).check_gmp("bin/ruby") }
  end

  # On macOS, libruby and GMP are each named by their @rpath in every file
  # that links them, libruby finds GMP beside it, bin/ruby finds libruby
  # in lib/, and each changed file is signed again.
  def test_a_macs_libraries_are_named_by_their_rpath
    Dir.mktmpdir do |prefix|
      lib = File.join(prefix, "lib")
      FileUtils.mkdir_p(File.join(lib, "ruby", "4.1.0", "arm64-darwin25"))
      %w[libruby.4.1.dylib libgmp.10.dylib ruby/4.1.0/arm64-darwin25/zlib.bundle].each { |name| FileUtils.touch(File.join(lib, name)) }
      File.symlink("libruby.4.1.dylib", File.join(lib, "libruby.dylib"))
      ruby, libruby, gmp = File.join(prefix, "bin", "ruby"), File.join(lib, "libruby.4.1.dylib"), File.join(lib, "libgmp.10.dylib")
      names = { libruby => "/built/lib/libruby.4.1.dylib", gmp => "/built/gmp/lib/libgmp.10.dylib" }
      links = { ruby => [libruby], libruby => [gmp], gmp => [], File.join(lib, "ruby", "4.1.0", "arm64-darwin25", "zlib.bundle") => [libruby] }
      commands = Class.new(Commands) do
        define_method(:capture) do |_tool, flag, path|
          (flag == "-D") ? "#{path}:\n#{names.fetch(path)}\n" : links.fetch(path).map { |each| names.fetch(each) }.join("\n")
        end
      end.new
      archive("arm64-darwin", "work", commands).use_rpath(prefix)

      assert_includes commands.ran, ["install_name_tool", "-id", "@rpath/libgmp.10.dylib", gmp]
      assert_includes commands.ran, ["install_name_tool", "-change", "/built/gmp/lib/libgmp.10.dylib", "@rpath/libgmp.10.dylib", libruby]
      assert_includes commands.ran, ["install_name_tool", "-change", "/built/lib/libruby.4.1.dylib", "@rpath/libruby.4.1.dylib", ruby]
      assert_includes commands.ran, ["install_name_tool", "-add_rpath", "@loader_path", libruby]
      assert_equal [libruby, gmp, ruby, File.join(lib, "ruby", "4.1.0", "arm64-darwin25", "zlib.bundle")].sort,
        commands.ran.select { |command| command.first == "codesign" }.map(&:last).sort
    end
  end

  # GMP builds for a family's generic processor, as a shared library
  # alone, and on x86_64 picks its code for the processor as it loads.
  def test_gmp_builds_shared_for_every_processor_of_the_family
    Dir.mktmpdir do |dir|
      commands = Commands.new(opt_in: true)
      commands.define_singleton_method(:platform) { Outfit::Platform.find("x86_64-linux") }
      gmp = RubyBuilder::Gmp.new(builder: commands, build_dir: dir)

      assert_equal File.join(dir, "gmp-prefix"), gmp.build
      ran = commands.ran.map { |command| command.reject { |word| word.is_a?(Hash) } }
      assert_equal [
        "./configure",
        "--prefix=#{dir}/gmp-prefix",
        "--build=x86_64-pc-linux-gnu",
        "--host=x86_64-pc-linux-gnu",
        "--enable-shared",
        "--disable-static",
        "--enable-fat",
        "CC=gcc -std=gnu17",
      ], ran[1]
      assert_includes ran, ["make", "-j#{Etc.nprocessors}", "check"]
      assert_equal ["make", "install"], ran.last
    end
  end

  # Only the opt-in ruby's Ruby links the libxcrypt its build makes.
  def test_only_a_glibc_opt_in_rubys_ruby_keeps_libxcrypt
    assert_includes archive("x86_64-linux", "work", Commands.new(opt_in: true)).outputs, "libxcrypt-prefix"
    refute_includes archive("x86_64-linux", "work").outputs, "libxcrypt-prefix"
    refute_includes archive("arm64-darwin", "work", Commands.new(opt_in: true)).outputs, "libxcrypt-prefix"
  end

  # A Ruby kept for later builds (RubyBuilder::BuiltRuby) keeps bin/ruby's
  # own object code, which a glibc ruby whose start code is under the LGPL
  # carries (RubyBuilder::Linux#relink), wherever the Ruby was compiled.
  def test_a_rubys_build_keeps_the_object_code_of_bin_ruby
    assert_includes archive("aarch64-linux", "work", Commands.new(opt_in: true)).outputs, "sources/ruby/main.o"
    assert_includes archive("x86_64-linux", "work").outputs, "sources/ruby/main.o"
  end

  # Lota and Tokra compile extensions against the archive wherever it is
  # unpacked, so what Ruby's install recorded of the build folder in
  # rbconfig.rb and ruby.pc is rewritten, and the check refuses an
  # archive in which any of it is left.
  def test_rbconfig_and_pkg_config_name_no_folder_of_the_build
    Dir.mktmpdir do |work|
      ruby = archive("x86_64-linux", work)
      build = File.join(work, "x86_64-linux")
      prefix = File.join(build, "ruby", ruby.version)
      xcrypt = File.join(build, "libxcrypt-prefix")
      deps = File.join(build, "deps")
      rbconfig = File.join(prefix, "lib", "ruby", "4.1.0+5", "x86_64-linux", "rbconfig.rb")
      pc = File.join(prefix, "lib", "pkgconfig", "ruby-4.1.pc")
      FileUtils.mkdir_p([File.dirname(rbconfig), File.dirname(pc), File.join(prefix, "include")])
      File.write(rbconfig, <<~RUBY)
        CONFIG["prefix"] = (TOPDIR || DESTDIR + "#{prefix}")
        CONFIG["configure_args"] = " '--prefix=#{prefix}' '--enable-load-relative' '--with-openssl-dir=#{deps}' '--with-libyaml-dir=#{deps}' 'CPPFLAGS=-I#{xcrypt}/include' 'LDFLAGS=-L#{xcrypt}/lib -static-libgcc'"
        CONFIG["CPPFLAGS"] = "-I#{xcrypt}/include $(DEFS) $(cppflags)"
        CONFIG["LDFLAGS"] = "-L. -L#{xcrypt}/lib -static-libgcc -fstack-protector-strong"
      RUBY
      File.write(pc, "prefix=#{prefix}\nexec_prefix=${prefix}\nlibdir=${exec_prefix}/lib\nLDFLAGS=-L. -L#{xcrypt}/lib -static-libgcc\n")

      ruby.relocate(prefix, [xcrypt])
      ruby.check_relocated(prefix)

      assert_equal <<~RUBY, File.read(rbconfig)
        CONFIG["prefix"] = (TOPDIR || DESTDIR + "/ruby/#{ruby.version}")
        CONFIG["configure_args"] = " '--prefix=/ruby/#{ruby.version}' '--enable-load-relative' 'CPPFLAGS=' 'LDFLAGS=-L$(libdir) -static-libgcc'"
        CONFIG["CPPFLAGS"] = "$(DEFS) $(cppflags)"
        CONFIG["LDFLAGS"] = "-L. -L$(libdir) -static-libgcc -fstack-protector-strong"
      RUBY
      assert_equal "prefix=${pcfiledir}/../..\nexec_prefix=${prefix}\nlibdir=${exec_prefix}/lib\nLDFLAGS=-L. -L${libdir} -static-libgcc\n",
        File.read(pc)
      File.write(File.join(prefix, "include", "config.h"), "#define SOMEWHERE \"#{deps}/include\"\n")
      error = assert_raises(RuntimeError) { ruby.check_relocated(prefix) }
      assert_includes error.message, "config.h: #define SOMEWHERE"
    end
  end

  # rustc and its standard library come from their pins, installed by
  # each tarball's own installer into one prefix that leads PATH for
  # every step, and a Mac's build targets the macOS floor.
  def test_the_pinned_rust_leads_the_builds_path
    Dir.mktmpdir do |dir|
      commands = Commands.new
      build = archive("arm64-darwin", dir, commands).ruby_build([])
      env = build.instance_variable_get(:@env)

      rust = File.join(dir, "arm64-darwin", "rust")
      assert_equal File.join(rust, "bin"), env.fetch("PATH").split(File::PATH_SEPARATOR).first
      assert_equal Outfit::Platform::MACOS_MINIMUM, env.fetch("MACOSX_DEPLOYMENT_TARGET")
      installs = commands.ran.select { |command| command.first == "sh" }
      assert_equal [["sh", "install.sh", "--prefix=#{rust}", "--disable-ldconfig"]] * 2, installs
      unpacked = commands.ran.select { |command| command.first == "tar" }.map { |command| command[2] }
      pinned = SOURCES.dig("ruby-build", "rust", "platforms", "arm64-darwin")
      assert_equal %w[rustc rust-std].map { |part| File.basename(pinned.dig(part, "url")) }, unpacked
      refute build.configure_options("/prefix", "/deps").any? { |option| option.start_with?("CPPFLAGS") }
    end
  end

  # Apple's clang refuses -static-libgcc ("unsupported option"), and with
  # it Ruby's configure finds no working compiler, so a Mac's build
  # passes no LDFLAGS of its own; macOS has no libgcc to take statically.
  def test_a_macs_build_links_with_no_libgcc_flag
    Dir.mktmpdir do |dir|
      options = archive("arm64-darwin", dir).ruby_build([]).configure_options("/prefix", "/deps")

      refute options.any? { |option| option.start_with?("LDFLAGS") }, options.inspect
    end
  end

  # What the archive carries is what a ruby carries: NOTICES.txt and the SBOM
  # in notices/, and, for an opt-in ruby's, the source of its LGPL library in
  # notices/sources/, made by
  # the license audit, which refuses an archive holding a file nothing
  # accounts for.
  def test_the_archive_carries_notices_an_sbom_and_the_source_of_its_lgpl_library
    Dir.mktmpdir do |dir|
      prefix = File.join(dir, "ruby", "4.1.0-preview1")
      work = File.join(dir, "work")
      pins, ruby_downloads = RubySourceTarball.write(FileUtils.mkdir_p(File.join(dir, "ruby-source")).first)
      ruby = archive("x86_64-linux", work, RubyBuilder.new(platform: Outfit::Platform.find("x86_64-linux"), work:, sources: pins, downloads: ruby_downloads, opt_in: true))
      rust = LicenseEvidence.of("rust-std-macos-linux")
      openssl = SOURCES.dig("musl-ruby", "openssl", "version")
      files = {
        "bin/ruby" => Binaries.elf(needed: %w[libcrypt.so.2 libc.so.6], payload: "ruby (revision #{RubySourcePin.revision}) #{rust} GCC: (Ubuntu 11.4.0)"),
        "lib/libcrypt.so.2" => Binaries.elf(needed: %w[libc.so.6], payload: "XCRYPT_4.4\0yescrypt-ROMhash"),
        "lib/libgmp.so.10" => Binaries.elf(needed: %w[libc.so.6], payload: "\x006.3.0\x00GNU MP: Cannot allocate memory"),
        "lib/ruby/4.1.0+5/x86_64-linux/openssl.so" => Binaries.elf(needed: %w[libc.so.6], payload: "OpenSSL #{openssl} /etc/pki/tls/certs/ca-bundle.crt"),
        "lib/ruby/4.1.0+5/set.rb" => "class Set; end\n",
        "libexec/cert.pem" => CaBundles.pinned,
      }
      files.each do |path, bytes|
        FileUtils.mkdir_p(File.dirname(File.join(prefix, path)))
        File.binwrite(File.join(prefix, path), bytes)
      end
      downloads = File.join(dir, "downloads")
      pretend = "pretend libxcrypt"
      pins = %w[libxcrypt gmp].to_h do |name|
        bytes = "pretend #{name}"
        FileUtils.mkdir_p(File.join(downloads, Digest::SHA256.hexdigest(bytes)))
        File.write(File.join(downloads, Digest::SHA256.hexdigest(bytes), "#{name}-pretend.tar.xz"), bytes)
        [name, { "version" => "1.0", "url" => "https://example.com/#{name}-pretend.tar.xz", "sha256" => Digest::SHA256.hexdigest(bytes) }]
      end
      sources = File.join(dir, "sources.yml")
      File.write(sources, pins.to_yaml)
      bundle = LicenseAudit::SourceBundle.new(platform: "x86_64-linux", sources:, downloads:, archive: true, opt_in: true)

      ruby.license(prefix, bundle:, readers: TestReaders.all)

      text = File.read(File.join(prefix, "notices", "NOTICES.txt"))
      assert_equal "Outfit's build of Ruby in this archive", text.lines.first.chomp
      assert_includes text, "notices/sources/libxcrypt/"
      assert_includes text, "notices/sources/gmp/"
      assert_equal "SPDX-2.3", JSON.parse(File.read(File.join(prefix, "notices", "sbom.spdx.json"))).fetch("spdxVersion")
      assert_equal pretend, File.read(File.join(prefix, "notices", "sources", "libxcrypt", "libxcrypt-pretend.tar.xz"))

      File.write(File.join(prefix, "stray.txt"), "nobody's\n")
      failure = assert_raises(LicenseAudit::Failure) { ruby.license(prefix, bundle:, readers: TestReaders.all) }
      assert_includes failure.message, "stray.txt"
    end
  end
end
