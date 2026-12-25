# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/ca_bundles"
require_relative "support/ruby_source_pin"
require_relative "support/ruby_source_tarball"
require_relative "support/without_crypt"
require_relative "../tasks/ruby_archive"

class RubyArchiveTest < Minitest::Test
  include WithoutCrypt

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

    def fetch_pin(pin) = fetch(pin.fetch("url"), pin.fetch("sha256"))

    def fetch(url, _sha256)
      File.basename(url)
    end

    def path(file) = file
  end

  def archive(platform, work, commands = Commands.new)
    RubyArchive.new(platform: Outfit::Platform.find(platform), work:, builder: commands)
  end

  # The Ruby is built from Ruby's source pin, with the libraries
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
  # computer that builds it has: configure finds crypt_r in the static
  # library of musl's hash functions, and looks for no other crypt(3).
  def test_a_default_glibc_ruby_finds_crypt_r_in_the_library_its_build_makes
    Dir.mktmpdir do |dir|
      linux = archive("x86_64-linux", dir)
      default = linux.ruby_build(linux.prefixes).configure_options("/prefix", "/deps")
      with = archive("x86_64-linux", dir, Commands.new(opt_in: true)).ruby_build(["/xcrypt"]).configure_options("/prefix", "/deps")
      mac = archive("arm64-darwin", dir).ruby_build([]).configure_options("/prefix", "/deps")

      assert_equal [linux.crypt.prefix], linux.prefixes
      assert_equal ["LIBS=-lmuslcrypt -ldl", "ac_cv_lib_crypt_crypt=no", "ac_cv_func_crypt=no"], default.grep(/\A(?:LIBS|ac_cv_.*crypt)/)
      assert_includes default, "CPPFLAGS=-I#{linux.crypt.prefix}/include"
      assert_equal 1, default.grep(%r{\ALDFLAGS=-L#{Regexp.escape(linux.crypt.prefix)}/lib }).size
      assert_equal ["LIBS=-ldl"], with.grep(/\A(?:LIBS|ac_cv_.*crypt)/)
      assert_empty mac.grep(/crypt/)
    end
  end

  # The license map says which crypt(3) an opt-in ruby has: musl's
  # functions, as a default ruby has, where the map lists them for both,
  # and libxcrypt where it lists that.
  def test_an_opt_in_glibc_ruby_has_the_crypt_that_the_map_lists
    Dir.mktmpdir do |dir|
      linux = archive("x86_64-linux", dir, Commands.new(opt_in: true))
      options = -> { linux.ruby_build(linux.prefixes).configure_options("/prefix", "/deps").grep(/\A(?:LIBS|ac_cv_.*crypt)/) }

      with_map(libxcrypt: false, musl: true) do
        assert_equal ["LIBS=-lmuslcrypt -ldl", "ac_cv_lib_crypt_crypt=no", "ac_cv_func_crypt=no"], options.call
        assert_equal [linux.gmp.prefix], linux.libraries
        assert_equal [linux.gmp.prefix, linux.crypt.prefix], linux.prefixes
        refute_includes linux.outputs, "libxcrypt-prefix"
      end
      with_map(libxcrypt: true, musl: true) do
        assert_equal ["LIBS=-ldl"], options.call
        assert_equal [linux.xcrypt, linux.gmp.prefix], linux.prefixes
      end
    end
  end

  # Runs its block as with a license map that lists +libxcrypt+ and
  # +musl+'s functions for every ruby, or for none.
  def with_map(libxcrypt:, musl:)
    stand_in(RubyBuilder::Linux.singleton_class, :libxcrypt?, libxcrypt) { stand_in(RubyBuilder::Crypt.singleton_class, :held?, musl) { yield } }
  end

  def stand_in(owner, name, answer)
    held = owner.instance_method(name)
    owner.remove_method(name)
    owner.define_method(name) { |*, **| answer }
    yield
  ensure
    owner.remove_method(name)
    owner.define_method(name, held)
  end

  # This repository's map lists libxcrypt for the opt-in glibc rubies, and
  # a caller's may list it for none.
  def test_only_a_ruby_whose_map_lists_libxcrypt_holds_it
    map = YAML.safe_load_file(LicenseAudit::MAP)
    held = -> (platform, opt_in) { RubyBuilder::Linux.libxcrypt?(platform, opt_in:, map:) }

    assert held.call("aarch64-linux", true)
    refute held.call("x86_64-linux", false)
    map.fetch("components").reject! { |entry| entry.fetch("id").start_with?("libxcrypt") }
    refute held.call("aarch64-linux", true)
  end

  # glibc 2.39, which only aarch64-linux's default ruby is linked against,
  # has an lchmod that works, and File.lchmod is the same in every glibc
  # ruby.
  def test_every_glibc_ruby_tells_configure_there_is_no_lchmod
    Dir.mktmpdir do |dir|
      options = -> (platform, opt_in) { archive(platform, dir, Commands.new(opt_in:)).ruby_build([]).configure_options("/prefix", "/deps") }

      %w[x86_64-linux aarch64-linux].product([false, true]).each { |platform, opt_in| assert_includes options.call(platform, opt_in), "ac_cv_func_lchmod=no" }
      refute_includes options.call("arm64-darwin", false), "ac_cv_func_lchmod=no"
    end
  end

  # A caller whose license map lists no code for String#crypt builds its
  # default glibc rubies as it did: configure finds no crypt(3), and the
  # method raises.
  def test_a_glibc_ruby_whose_map_lists_no_crypt_tells_configure_there_is_none
    Dir.mktmpdir do |dir|
      without_crypt do
        linux = archive("x86_64-linux", dir)
        options = linux.ruby_build(linux.prefixes).configure_options("/prefix", "/deps")

        assert_empty linux.prefixes
        assert_equal ["LIBS=-ldl", "ac_cv_lib_crypt_crypt=no", "ac_cv_func_crypt=no", "ac_cv_func_crypt_r=no"], options.grep(/\A(?:LIBS|ac_cv_.*crypt)/)
        assert_empty options.grep(/\ACPPFLAGS/)
      end
    end
  end

  # A default glibc ruby's build makes the library before Ruby's configure
  # looks for it, installs none of it, and gives libruby no RPATH.
  def test_a_default_glibc_rubys_build_makes_musls_functions_before_ruby
    Dir.mktmpdir do |work|
      commands = Commands.new
      ruby = archive("x86_64-linux", work, commands)
      steps = []
      crypt = Object.new
      crypt.define_singleton_method(:prefix) { "/crypt" }
      crypt.define_singleton_method(:build) { steps << :crypt }
      ruby.define_singleton_method(:crypt) { crypt }
      ruby.define_singleton_method(:ruby_build) do |prefixes|
        steps << [:ruby_build, prefixes]
        Object.new.tap { |built| built.define_singleton_method(:call) { |into| steps << [:ruby, into] } }
      end

      ruby.__send__(:build, ruby.prefix)

      assert_equal [:crypt, [:ruby_build, ["/crypt"]], [:ruby, ruby.prefix]], steps
      assert_equal [["patchelf", "--force-rpath", "--set-rpath", "$ORIGIN/../lib", File.join(ruby.prefix, "bin", "ruby")]], commands.ran
    end
  end

  # The static library is in no ruby, so a gem's extension or a program
  # that takes its libraries from rbconfig.rb or ruby.pc must not be told
  # to link it.
  def test_rbconfig_and_pkg_config_link_no_library_of_the_builds
    Dir.mktmpdir do |work|
      ruby = archive("x86_64-linux", work)
      prefix = ruby.prefix
      rbconfig = File.join(prefix, "lib", "ruby", "4.1.0", "x86_64-linux", "rbconfig.rb")
      pc = File.join(prefix, "lib", "pkgconfig", "ruby-4.1.pc")
      FileUtils.mkdir_p([File.dirname(rbconfig), File.dirname(pc)])
      File.write(rbconfig, %(CONFIG["LIBS"] = "-lm -lpthread "\nCONFIG["MAINLIBS"] = "-lz -lmuslcrypt -ldl -lm "\nCONFIG["configure_args"] = " 'LIBS=-lmuslcrypt -ldl'"\n))
      File.write(pc, "MAINLIBS=-lmuslcrypt -ldl\n")

      error = assert_raises(RuntimeError) { ruby.check_relocated(prefix) }
      assert_includes error.message, "rbconfig.rb: CONFIG[\"MAINLIBS\"]"
      ruby.relocate(prefix, ruby.prefixes)
      ruby.check_relocated(prefix)

      assert_equal %(CONFIG["LIBS"] = "-lm -lpthread "\nCONFIG["MAINLIBS"] = "-lz -ldl -lm "\nCONFIG["configure_args"] = " 'LIBS=-ldl'"\n), File.read(rbconfig)
      assert_equal "MAINLIBS=-ldl\n", File.read(pc)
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
      [archive("x86_64-linux", dir), archive("arm64-darwin", dir), archive("aarch64-linux", dir)].each do |without|
        refute_includes without.outputs, "gmp-prefix"
        assert_includes without.ruby_build(without.libraries).configure_options("/prefix", "/deps"), "--without-gmp"
      end
      assert_includes archive("aarch64-linux", dir, Commands.new(opt_in: true)).outputs, "gmp-prefix"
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

  # Gems compile extensions against the ruby wherever it is unpacked, so
  # what Ruby's install recorded of the build folder in rbconfig.rb and
  # ruby.pc is removed or rewritten, and the check refuses a Ruby in which
  # any of it is left. The -L of a library that the Ruby links goes whole:
  # with the ruby's own lib in its place, a shell splits it where the
  # ruby's folder has a space in its path.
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
        CONFIG["configure_args"] = " '--prefix=/ruby/#{ruby.version}' '--enable-load-relative' 'CPPFLAGS=' 'LDFLAGS=-static-libgcc'"
        CONFIG["CPPFLAGS"] = "$(DEFS) $(cppflags)"
        CONFIG["LDFLAGS"] = "-L. -static-libgcc -fstack-protector-strong"
      RUBY
      assert_equal "prefix=${pcfiledir}/../..\nexec_prefix=${prefix}\nlibdir=${exec_prefix}/lib\nLDFLAGS=-L. -static-libgcc\n",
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

  # What a builder answers a command that prints: the text +answers+
  # gives for the command's first word, or "true".
  class Printing < Commands
    def initialize(answers = {}, **)
      super(**)
      @answers = answers
    end

    def capture(*command) = @answers.fetch(command.first.to_s.then { |word| File.basename(word) }) { "true" }
  end

  # The Ruby is built, pruned, and checked in its build folder, which is
  # emptied first; a Mac's libraries are then named by their rpath, and a
  # glibc Linux ruby's are not.
  def test_the_ruby_is_built_pruned_and_checked_in_a_fresh_folder
    %w[x86_64-linux arm64-darwin].each do |platform|
      Dir.mktmpdir do |work|
        ruby = archive(platform, work)
        FileUtils.mkdir_p(ruby.build_dir)
        File.write(File.join(ruby.build_dir, "left-by-an-earlier-build"), "")
        steps = []
        ruby.define_singleton_method(:build) { |prefix| (steps << [:build, prefix, Dir.exist?(build_dir)]).then { prefix } }
        %i[prune use_rpath check].each { |step| ruby.define_singleton_method(step) { |prefix| steps << [step, prefix] } }

        assert_equal ruby.prefix, ruby.ruby
        expected = [[:build, ruby.prefix, false], [:prune, ruby.prefix], *([[:use_rpath, ruby.prefix]] unless platform == "x86_64-linux"), [:check, ruby.prefix]]
        assert_equal expected, steps
      end
    end
  end

  # The Linux Ruby builds libxcrypt and GMP where it links them, puts
  # libcrypt where gems find it, and gives its programs their RPATHs; the
  # Mac's builds neither, and both rewrite what the install recorded.
  def test_the_build_makes_the_libraries_the_ruby_links_and_installs_them_into_its_prefix
    Dir.mktmpdir do |work|
      commands = Commands.new(opt_in: true)
      ruby = archive("x86_64-linux", work, commands)
      prefix = ruby.prefix
      FileUtils.mkdir_p([File.join(prefix, "lib"), File.join(ruby.xcrypt, "lib")])
      File.write(File.join(ruby.xcrypt, "lib", "libcrypt.so.2.0.0"), "libcrypt")
      File.symlink("libcrypt.so.2.0.0", File.join(ruby.xcrypt, "lib", "libcrypt.so.2"))
      steps = []
      gmp = Object.new
      gmp.define_singleton_method(:prefix) { "/gmp" }
      gmp.define_singleton_method(:build) { steps << :gmp_build }
      gmp.define_singleton_method(:install) { |into| steps << [:gmp_install, into] }
      ruby.define_singleton_method(:gmp) { gmp }
      ruby.define_singleton_method(:ruby_build) do |libraries|
        steps << [:ruby_build, libraries]
        Object.new.tap { |built| built.define_singleton_method(:call) { |into| steps << [:ruby, into] } }
      end

      assert_equal prefix, ruby.__send__(:build, prefix)

      assert_equal [:gmp_build, [:ruby_build, [ruby.xcrypt, "/gmp"]], [:ruby, prefix], [:gmp_install, prefix]], steps
      assert_equal "libcrypt", File.read(File.join(prefix, "lib", "libcrypt.so.2"))
      assert_equal "libcrypt.so.2", File.readlink(File.join(prefix, "lib", "libcrypt.so"))
      assert_includes commands.ran.map(&:first), "./configure"
      assert_includes commands.ran, ["patchelf", "--force-rpath", "--set-rpath", "$ORIGIN/../lib", File.join(prefix, "bin", "ruby")]
    end
  end

  def test_the_mac_builds_no_libraries_of_its_own_and_sets_no_rpaths_for_linux
    Dir.mktmpdir do |work|
      commands = Commands.new
      ruby = archive("arm64-darwin", work, commands)
      built = []
      ruby.define_singleton_method(:ruby_build) do |libraries|
        Object.new.tap { |step| step.define_singleton_method(:call) { |into| built << [libraries, into] } }
      end

      ruby.__send__(:build, ruby.prefix)

      assert_equal [[[], ruby.prefix]], built
      assert_empty commands.ran
    end
  end

  def test_a_libxcrypt_that_built_no_versioned_library_fails_the_build
    Dir.mktmpdir do |work|
      ruby = archive("x86_64-linux", work, Commands.new(opt_in: true))
      FileUtils.mkdir_p(File.join(ruby.xcrypt, "lib"))
      File.write(File.join(ruby.xcrypt, "lib", "libcrypt.so"), "")

      error = assert_raises(RuntimeError) { ruby.__send__(:install_libcrypt, ruby.xcrypt, ruby.prefix) }

      assert_equal "libxcrypt built no libcrypt.so.N", error.message
    end
  end

  # Both JITs are compiled in, or the check fails, and the other checks
  # run on the folder: the floor and the relocation on every platform, the
  # libraries only on Linux.
  def test_the_check_runs_each_of_its_parts_and_both_jits
    { "x86_64-linux" => %i[check_libraries], "arm64-darwin" => [] }.each do |platform, extra|
      ruby = archive(platform, "work", Printing.new)
      steps = []
      %i[check_relocated check_floor check_libraries check_gmp].each { |step| ruby.define_singleton_method(step) { |*arguments| steps << [step, *arguments] } }

      ruby.__send__(:check, "/prefix")

      assert_equal [[:check_relocated, "/prefix"], [:check_floor, "/prefix"], *extra.map { |step| [step, "/prefix/bin/ruby"] }, [:check_gmp, "/prefix/bin/ruby"]], steps
    end
  end

  def test_a_ruby_that_leaves_a_jit_disabled_fails_the_check
    ruby = archive("arm64-darwin", "work", Printing.new({ "ruby" => "false" }))
    %i[check_relocated check_floor check_gmp].each { |step| ruby.define_singleton_method(step) { |*| nil } }

    error = assert_raises(RuntimeError) { ruby.__send__(:check, "/prefix") }

    assert_equal "/prefix/bin/ruby --yjit leaves YJIT disabled", error.message
  end

  # A compiled file may need no more than the floor: glibc's on Linux,
  # which an opt-in ruby lowers, and macOS's on a Mac.
  def test_a_compiled_file_that_needs_more_than_the_floor_fails_the_check
    Dir.mktmpdir do |prefix|
      write = lambda do |name, bytes|
        FileUtils.mkdir_p(File.dirname(File.join(prefix, name)))
        File.binwrite(File.join(prefix, name), bytes)
      end
      write.call("bin/ruby", Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.34]))
      write.call("lib/ruby/zlib.so", Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.99]))
      write.call("lib/ruby/zlib.bundle", Binaries.macho(minos: "27.0"))
      readers = TestReaders.all

      linux = archive("aarch64-linux", "work")
      error = assert_raises(RuntimeError) { linux.__send__(:check_floor, prefix, readers:) }
      assert_equal "these need more than 2.39: #{File.join(prefix, 'lib/ruby/zlib.so')} (2.99)", error.message
      opt_in = archive("aarch64-linux", "work", Commands.new(opt_in: true))
      error = assert_raises(RuntimeError) { opt_in.__send__(:check_floor, prefix, readers:) }
      assert_equal "these need more than 2.28: #{File.join(prefix, 'bin/ruby')} (2.34), #{File.join(prefix, 'lib/ruby/zlib.so')} (2.99)", error.message
      mac = archive("arm64-darwin", "work")
      error = assert_raises(RuntimeError) { mac.__send__(:check_floor, prefix, readers:) }
      assert_equal "these need more than #{Outfit::Platform::MACOS_MINIMUM}: #{File.join(prefix, 'lib/ruby/zlib.bundle')} (27.0)", error.message
    end
  end

  def test_compiled_files_within_the_floor_pass_the_check
    Dir.mktmpdir do |prefix|
      FileUtils.mkdir_p(File.join(prefix, "bin"))
      File.binwrite(File.join(prefix, "bin", "ruby"), Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.34]))

      assert_nil archive("aarch64-linux", "work").__send__(:check_floor, prefix, readers: TestReaders.all)
    end
  end

  # bin/ruby finds libruby by an RPATH that LD_LIBRARY_PATH can't
  # override, and needs only the libraries a glibc ruby may.
  def test_bin_ruby_needs_an_rpath_and_only_the_libraries_a_glibc_ruby_may
    dynamic = <<~READELF
      0x0000000000000001 (NEEDED)             Shared library: [libruby.so.4.1]
      0x0000000000000001 (NEEDED)             Shared library: [libc.so.6]
      0x000000000000000f (RPATH)              Library rpath: [$ORIGIN/../lib]
    READELF
    check = -> (text) { archive("x86_64-linux", "work", Printing.new({ "readelf" => text })).__send__(:check_libraries, "bin/ruby") }

    assert_nil check.call(dynamic)
    assert_equal "bin/ruby has a RUNPATH, which LD_LIBRARY_PATH overrides", assert_raises(RuntimeError) { check.call("#{dynamic}(RUNPATH)\n") }.message
    assert_equal "bin/ruby has no RPATH of $ORIGIN/../lib", assert_raises(RuntimeError) { check.call("(NEEDED) Shared library: [libc.so.6]\n") }.message
    foreign = dynamic.sub("libc.so.6", "libz.so.1")
    assert_equal "bin/ruby needs libraries the ruby does not hold: libz.so.1", assert_raises(RuntimeError) { check.call(foreign) }.message
  end

  # A Mac's libruby alone is named by its rpath, with no GMP to find
  # beside it.
  def test_a_mac_without_gmp_gives_libruby_no_rpath_to_its_own_folder
    Dir.mktmpdir do |prefix|
      lib = File.join(prefix, "lib")
      FileUtils.mkdir_p(lib)
      FileUtils.touch(File.join(lib, "libruby.4.1.dylib"))
      commands = Class.new(Commands) do
        def capture(_tool, flag, _path) = (flag == "-D") ? "libruby:\n/built/libruby.4.1.dylib\n" : ""
      end.new

      archive("arm64-darwin", "work", commands).use_rpath(prefix)

      refute_includes commands.ran.map { |command| command[2] }, "@loader_path"
    end
  end
end
