# frozen_string_literal: true

require "etc"
require "fileutils"
require "rbconfig"
require_relative "recipe"

class RubyBuilder
  # iOS and iPadOS, visionOS, and Android: CRuby built from its own source
  # for a phone or a headset, shared, with each of its extensions a file, and with YJIT and
  # ZJIT where the phone lets an app run code it writes (Android;
  # jit_options).
  #
  # No prebuilt Ruby exists for a phone, so a mobile ruby is built as
  # xord/cruby (the ruby behind RubySketch on the App Store) and
  # Termux build theirs, after the mobile spike (branch spike/mobile,
  # spike/mobile/FINDINGS.txt): Ruby's own configure and make, cross-
  # compiling for each target with Xcode's or the NDK's compiler, against
  # OpenSSL and libyaml built the same way, as a shared library with each
  # extension a file, and no JIT on iOS. A miniruby built for
  # the build machine from the same source writes the builtin binary a
  # cross build cannot. Each subclass names its targets' toolchains and
  # packs what they built: an XCFramework for iOS and for visionOS (IOS),
  # an AAR for Android (Android).
  class Mobile < Recipe
    # A system of Apple's that a ruby runs on: its +name+, as Apple writes
    # it; the oldest version of it a ruby runs on (+minimum+); and the
    # variable of the environment that Xcode's tools read that version from
    # (+deployment_target+).
    AppleSystem = Data.define(:name, :minimum, :deployment_target)

    # One slice of a mobile ruby: the target name Outfit gives it, what
    # Ruby calls its platform there, its
    # compiler's target triple, OpenSSL's name for it, and for Android the
    # ABI, or for iOS the AppleSystem, the SDK, the XCFramework's slice, and
    # the platform its bundles are for (+bundle_platform+), as
    # CFBundleSupportedPlatforms gives it.
    class Target < Data.define(:name, :ruby_platform, :triple, :openssl, :system, :sdk, :slice, :bundle_platform, :abi)
      def self.new(name:, ruby_platform:, triple:, openssl:, system: nil, sdk: nil, slice: nil, bundle_platform: nil, abi: nil)
        super
      end

      # Where the slice is in the ruby, as the license map's prefixes give
      # it.
      def prefix
        "#{PACKAGE}.xcframework/#{slice}/"
      end

      # Whether the slice is for Apple's Simulator.
      def simulator?
        sdk.to_s.end_with?("simulator")
      end
    end

    # A mobile ruby: its name, which its release assets carry, the
    # platforms whose computers build it, and its targets.
    class Platform < Data.define(:name, :hosts, :targets)
      # The ruby with those of its targets whose slices the license map
      # +map+ lists among the platform's prefixes. The audit fails a slice
      # that the map doesn't list, so the one list also says what to build,
      # and an iOS ruby whose map lists no slice for visionOS holds none.
      # Raises when the map lacks the platform, and when the list has a slice
      # that no target is for, or one of a system's two alone: only the
      # Simulator's is checked, so a device's alone would ship with no
      # check. Android's ruby has no slices, and always all of its targets.
      def held(map: YAML.safe_load_file(LicenseAudit::MAP))
        facts = map.fetch("platforms").fetch(name) { raise "inputs/licenses.yml has no #{name} among its platforms, which its rubies need" }
        listed = facts["prefixes"] or return self
        systems = targets.select { |target| listed.include?(target.prefix) }.map(&:system)
        held = targets.select { |target| systems.include?(target.system) }
        return with(targets: held) if held.map(&:prefix).sort == listed.sort

        raise "inputs/licenses.yml's prefixes for #{name} are #{listed.join(', ')}, where an #{name} ruby holds both slices of a system or neither, " \
          "of these: #{targets.map(&:prefix).join(', ')}"
      end

      def windows?
        false
      end

      def to_s
        name
      end
    end

    # The folder the Rubies of a phone's targets are built in (ruby_build and
    # ruby_root), as BuiltRuby keeps and unpacks it, and the paths in it,
    # relative to it, that a build keeps for the next: the rest is what
    # only compiling reads.
    Rubies = Data.define(:build_dir, :outputs)

    # iOS and iPadOS, whose oldest version is xord/cruby's floor.
    IPHONEOS = AppleSystem.new(name: "iOS", minimum: "15.0", deployment_target: "IPHONEOS_DEPLOYMENT_TARGET")

    # visionOS, from its first version, whose Ruby is built as iOS's is.
    XROS = AppleSystem.new(name: "visionOS", minimum: "1.0", deployment_target: "XROS_DEPLOYMENT_TARGET")

    # The oldest Android: API 34, Android 14, the oldest that Google still
    # gave security updates on 2026-12-16 (https://endoflife.date/android),
    # since Outfit doesn't support a platform after its end of life. The
    # check runs ruby/spec on an emulator of it (inputs/phones.yml).
    ANDROID_API = 34

    IOS_TARGETS = [
      Target.new(name: "arm64-ios", ruby_platform: "arm64-darwin", triple: "arm64-apple-ios#{IPHONEOS.minimum}", openssl: "ios64-xcrun",
        system: IPHONEOS, sdk: "iphoneos", slice: "ios-arm64", bundle_platform: "iPhoneOS"),
      Target.new(name: "arm64-ios-simulator", ruby_platform: "arm64-darwin", triple: "arm64-apple-ios#{IPHONEOS.minimum}-simulator",
        openssl: "iossimulator-arm64-xcrun", system: IPHONEOS, sdk: "iphonesimulator", slice: "ios-arm64-simulator",
        bundle_platform: "iPhoneSimulator"),
    ].freeze

    VISIONOS_TARGETS = [
      Target.new(name: "arm64-visionos", ruby_platform: "arm64-darwin", triple: "arm64-apple-xros#{XROS.minimum}", openssl: "ios64-xcrun",
        system: XROS, sdk: "xros", slice: "xros-arm64", bundle_platform: "XROS"),
      Target.new(name: "arm64-visionos-simulator", ruby_platform: "arm64-darwin", triple: "arm64-apple-xros#{XROS.minimum}-simulator",
        openssl: "iossimulator-arm64-xcrun", system: XROS, sdk: "xrsimulator", slice: "xros-arm64-simulator",
        bundle_platform: "XRSimulator"),
    ].freeze

    # The platforms whose rubies Xcode's compilers build and an XCFramework
    # holds (IOS).
    APPLE = %w[ios visionos].freeze

    # Every target a phone's ruby can hold: which slices one of APPLE's
    # holds is the license map's to say (Platform#held). An iOS ruby can
    # hold visionOS's too, as build-tools 1.6.0 promised, until a major
    # version takes that out: a ruby of visionOS's own does the same for an
    # app, and leaves an app for iPhone alone without slices it can't use.
    PLATFORMS = {
      "ios" => Platform.new(name: "ios", hosts: %w[arm64-darwin], targets: [*IOS_TARGETS, *VISIONOS_TARGETS]),
      "visionos" => Platform.new(name: "visionos", hosts: %w[arm64-darwin], targets: VISIONOS_TARGETS),
      "android" => Platform.new(name: "android", hosts: %w[x86_64-linux arm64-darwin], targets: [
        Target.new(name: "aarch64-linux-android", ruby_platform: "aarch64-linux-android", triple: "aarch64-linux-android",
          openssl: "android-arm64", abi: "arm64-v8a"),
        Target.new(name: "x86_64-linux-android", ruby_platform: "x86_64-linux-android", triple: "x86_64-linux-android",
          openssl: "android-x86_64", abi: "x86_64"),
      ]),
    }.freeze

    # What begins the bundle identifier of each framework, and the
    # package of the AAR's manifest.
    IDENTIFIER = "org.setdef.outfit"

    # The name of the iOS framework and of the Android AAR: CRuby,
    # outfitted with what it needs to run on a phone.
    PACKAGE = "OutfittedRuby"

    # Static libruby, as Ruby's build names it: libruby-static.a, or on
    # Apple systems libruby.MAJOR.MINOR-static.a.
    LIBRUBY = /\Alibruby(?:\.[\d.]+)?-static\.a\z/

    # The name configure is told for Ruby's shared library, which is also
    # the name of the library an Android app's native code links:
    # libruby.so, unversioned on both phones, as an app's own build
    # expects to find it.
    SONAME = "ruby"

    # The extensions configure is told to leave out: Windows' and Ruby's
    # tests'.
    WITHOUT = %w[win32 win32ole -test-/*].freeze

    def hosts
      @builder.platform.hosts
    end

    def build(stage)
      @roots = rubies
      @roots.each_value { |root| finish_tree(root) }
      package(stage)
    end

    # The folder each target's Ruby is installed into, by target, as make
    # leaves it: a Ruby built here, and, in a subclass that keeps them
    # (IOSCrossBuild), one an earlier build kept.
    private def rubies
      compile_rubies
    end

    # Builds Ruby for every target, and returns the folder each installed
    # into, by target.
    private def compile_rubies
      @source = prepare_source(ruby_source)
      @host = build_host_miniruby
      @builder.platform.targets.to_h { |target| [target, build_target(target)] }
    end

    # The folder every target's Ruby is built and installed in, which
    # holds nothing else a build writes.
    private def rubies_dir
      File.join(@build_dir, "rubies")
    end

    # The folder Ruby's source is unpacked in, whose gems/bundled_gems the
    # pruning reads (#bundled_gems), and the folders Ruby is built in for
    # +target+ and installed into.
    private def ruby_source
      File.join(rubies_dir, "source")
    end

    private def ruby_build(target)
      File.join(rubies_dir, target.name, "ruby")
    end

    private def ruby_root(target)
      File.join(rubies_dir, target.name, "root")
    end

    private def pin(name)
      @builder.sources.fetch("mobile").fetch(name)
    end

    # How GMP is built for the Ruby of +target+, into a prefix beside it.
    private def gmp(target)
      Gmp.new(builder: @builder, build_dir: File.join(rubies_dir, target.name), target: Gmp::PHONES.fetch(target.name), env: gmp_environment)
    end

    # What GMP's build needs of this computer beside what BUILD.txt gives:
    # nothing, unless a subclass's tools are in a folder of its own.
    private def gmp_environment
      {}
    end

    # Ruby's source tarball, unpacked into the fresh folder +source+,
    # with this platform's series of Outfit's patches applied (Patches).
    # Ruby builds as a shared library, so its bundled
    # gems' extensions build as files, as a desktop's do.
    # Each target builds in a source folder of its own (build_target),
    # and the build machine's miniruby from one more.
    private def prepare_source(source)
      ruby = @builder.sources.fetch("ruby")
      unpack_into(ruby, source)
      Patches.apply(source, @builder.platform.name, ruby.fetch("version"))
      source
    end

    # Unpacks the tarball +pin+ names into a fresh folder named +name+
    # and returns the folder it holds.
    private def unpack(pin, name)
      unpack_into(pin, File.join(@build_dir, "sources", name))
    end

    # Unpacks the tarball +pin+ names into the fresh folder +folder+, and
    # returns it.
    private def unpack_into(pin, folder)
      tarball = @builder.fetch(pin.fetch("url"), pin.fetch("sha256"))
      FileUtils.rm_rf(folder)
      FileUtils.mkdir_p(folder)
      @builder.run("tar", "-xzf", tarball, "-C", folder, "--strip-components=1")
      folder
    end

    # A miniruby for the build machine, from the same source: a cross
    # build cannot run its own miniruby, so configure.ac (lines 1629 to
    # 1632 at 4.1.0-preview1) leaves out the builtin binary, and builtin.c
    # falls back to mini_builtin.c, which never loads gem_prelude, so the
    # Ruby boots with no RubyGems. An iseq binary depends only on Ruby's
    # version, endianness, and word size (compile.c,
    # ibf_load_setup_bytes), so this miniruby writes the one the target's
    # Ruby would, once it is built with the target's JITs (jits): the
    # binary holds the builtins this miniruby loaded (RubyVM.each_builtin,
    # miniinit.c, and template/builtin_binary.rbbin.tmpl), and a Ruby
    # without YJIT never loads yjit.rb (vm.c, lines 5101 to 5103, stubs
    # Init_builtin_yjit), which a Ruby with YJIT then looks for at boot
    # (inits.c, line 92) and stops at, "[BUG] builtin_lookup: can not find
    # yjit" (builtin.c, line 68). Beside it, dump_ast, the program that
    # turns the builtin Ruby files into the .rbinc files the build
    # compiles in: a cross build would compile it for the target, which
    # the build machine cannot run, and configure.ac (lines 119 to 136)
    # takes the build machine's instead with --with-dump-ast.
    private def build_host_miniruby
      host = File.join(@build_dir, "host")
      FileUtils.mkdir_p(host)
      logged("host-configure", File.join(@source, "configure"), "--disable-shared", *jits, "--disable-install-doc",
        "--with-baseruby=#{RbConfig.ruby}", chdir: host, env: host_environment)
      logged("host-make", "make", "-j#{Etc.nprocessors}", "miniruby", "dump_ast", chdir: host, env: host_environment)
      host
    end

    # The build machine's own compiler, whatever a cross build set.
    private def host_environment
      %w[CC CXX CFLAGS CPPFLAGS LDFLAGS AR RANLIB IPHONEOS_DEPLOYMENT_TARGET XROS_DEPLOYMENT_TARGET].to_h { |name| [name, nil] }
    end

    # Builds Ruby, with the libraries it links, for +target+, and
    # returns the folder it installed into: its prefix, lib/ruby and
    # include/ among it, as make leaves it (#finish_tree).
    #
    # Ruby is configured in its own source folder, as rv-ruby configures
    # the Ruby a desktop ruby is (Abstract/rv-ruby.rb, lines 157 to
    # 174, at spinel-coop/rv-ruby f57186e). tool/rbinstall.rb evaluates
    # each default gem's gemspec in the folder make runs in, and its
    # load_gemspec (lines 921 to 928 at 4.1.0-preview1) puts lib/ before
    # each .rb file the gemspec lists that is not there. Built in another
    # folder, io-nonblock's specification listed
    # lib/ext/io/nonblock/extconf.rb, and RubyGems' register_default_spec
    # (lib/rubygems.rb, lines 1312 to 1342) took it for a gem whose files
    # sit under lib/, and left out io/nonblock.bundle, so
    # require "io/nonblock" loaded the extension without activating the
    # gem; bundler's listed none of the files its gemspec globs for.
    private def build_target(target)
      deps = build_dependencies(target)
      build = ruby_build(target)
      root = ruby_root(target)
      FileUtils.rm_rf(root)
      prepare_source(build)
      logged("#{target.name}-configure", "./configure", *configure_options(target, deps), chdir: build,
        env: environment(target))
      use_host_builtin_binary(build)
      logged("#{target.name}-make", "make", "-j#{Etc.nprocessors}", *make_variables, chdir: build, env: environment(target))
      @extension_api = Mobile.extension_api(build)
      logged("#{target.name}-install", "make", "install-nodoc", "DESTDIR=#{root}", *make_variables, chdir: build,
        env: environment(target))
      @archives ||= {}
      @archives[target] = archives(build)
      root
    end

    # Prunes the Ruby installed in +root+ as a desktop ruby prunes
    # Ruby.
    private def finish_tree(root)
      ruby = File.join(root, "lib", "ruby")
      # Every bundled gem, as Ruby's own install puts them in a desktop's
      # Ruby built from source, win32-registry too, though it calls Windows'
      # kernel32.dll through fiddle and loads nowhere else
      # (lib/win32/registry.rb, line 166 at 0.1.2): requiring it raises
      # Fiddle::DLError on a phone as on a desktop.
      Pruning.prune(ruby, bundled_gems)
    end

    # The bundled gems the Ruby's own source lists (Pruning.bundled_gems),
    # which a later snapshot of Ruby's master may add to.
    private def bundled_gems
      Pruning.bundled_gems(@source)
    end

    # The ABI version of the Ruby built in the folder +build+, as RubyGems
    # names its gems' extension folders (Gem.extension_api_version): the
    # build's rbconfig.rb's ruby_version, with -static for a Ruby without
    # a shared libruby (ENABLE_SHARED).
    def self.extension_api(build)
      rbconfig = File.read(File.join(build, "rbconfig.rb"))
      version = rbconfig[/^\s*CONFIG\["ruby_version"\] = "([^"]+)"/, 1] or raise "#{build}/rbconfig.rb names no ruby_version"
      (rbconfig[/^\s*CONFIG\["ENABLE_SHARED"\] = "([^"]+)"/, 1] == "yes") ? version : "#{version}-static"
    end

    # What make is told for every target. common.mk (lines 350 to 359 at
    # 4.1.0-preview1) hands configure-ext.mk --without-ext=-test- when
    # cross-compiling, which takes the place of the list configure was
    # given (--with-out-ext), so the bundled gems' own builds came back;
    # with yes_cross_compiling empty it hands nothing, and the list, which
    # names -test- itself, holds.
    MAKE_VARIABLES = ["yes_cross_compiling="].freeze

    # What make is told: MAKE_VARIABLES, and what a subclass adds.
    private def make_variables
      MAKE_VARIABLES
    end

    # Ruby's gems/bundled_gems may name a commit for a bundled gem (debug,
    # irb, and prism in 4.1.0-preview1; debug at master 9edafa91ca), and
    # where the build machine has git, extract-gems clones each from
    # GitHub and builds its gem from that commit (common.mk, lines 1573 to
    # 1589 at 4.1.0-preview1) in place of the one the tarball carries in
    # gems/. Without git (configure.ac, lines 138 to 156) the build takes
    # the tarball's, which its SHA-256 pins, and downloads nothing.
    NO_GIT = "--without-git"

    # The extensions configure is told to leave out of every target's
    # Ruby: WITHOUT, and what a subclass adds.
    private def without_extensions
      WITHOUT
    end

    # What configure is told for every target: a shared Ruby named
    # SONAME, every extension a file, with the JIT the platform allows
    # (jit_options), finding its library relative to itself, built with
    # the libraries built for the target and none of the build machine's
    # (PKG_CONFIG=false), without the extensions without_extensions names,
    # and without GMP (LGPL) unless the ruby holds it (gmp?).
    private def configure_options(target, deps)
      [
        "--host=#{host_triple(target)}",
        "--target=#{host_triple(target)}",
        "--prefix=/",
        "--enable-load-relative",
        "--enable-shared",
        "--with-soname=#{SONAME}",
        *jit_options(target),
        "--disable-install-doc",
        "--disable-install-rdoc",
        NO_GIT,
        "--with-baseruby=#{RbConfig.ruby}",
        "--with-dump-ast=#{File.join(@host, 'dump_ast')}",
        "--with-openssl-dir=#{deps.fetch(:openssl)}",
        "--with-libyaml-dir=#{deps.fetch(:libyaml)}",
        *("--without-gmp" unless gmp?),
        "--with-out-ext=#{without_extensions.join(',')}",
        "PKG_CONFIG=false",
        *target_options(target, deps),
      ]
    end

    # What configure is told of Ruby's JITs where a phone gives an app no
    # memory it may write code into and run: neither is built.
    NO_JIT = %w[--disable-yjit --disable-zjit].freeze

    # Which of Ruby's JITs are built, as configure is told it for each
    # target and for the build machine's miniruby alike, whose builtin
    # binary must hold the builtins of the same JITs
    # (build_host_miniruby): none, unless a subclass builds one.
    private def jits
      NO_JIT
    end

    # What configure is told of Ruby's JITs for +target+: which are built
    # (jits), and nothing more, unless a subclass needs tools for them.
    private def jit_options(_target)
      jits
    end

    # The JITs configure chose for the Ruby whose Makefile is +makefile+:
    # YJIT_SUPPORT and ZJIT_SUPPORT (template/Makefile.in, lines 110 and
    # 113 at 4.1.0-preview1).
    def self.jits_built(makefile)
      text = File.read(makefile)
      %w[YJIT_SUPPORT ZJIT_SUPPORT].to_h { |name| [name, text[/^#{name}=(.*)$/, 1] || raise("#{makefile} has no #{name}")] }
    end

    # Writes the build machine's builtin binary into the target's build
    # folder, and keeps make from replacing it with the empty stub a cross
    # build writes: a rule after GNUmakefile's includes overrides
    # common.mk's recipe.
    private def use_host_builtin_binary(build)
      binary = File.join(build, "builtin_binary.rbbin")
      @builder.run(File.join(@host, "miniruby"), "-I#{File.join(@source, 'lib')}", "-I.", "-I.ext/common",
        File.join(@source, "tool", "generic_erb.rb"), "-o", binary, File.join(@source, "template", "builtin_binary.rbbin.tmpl"),
        chdir: @host)
      raise "#{binary} holds no builtin binary" unless File.read(binary).include?("BUILTIN_BINARY_SIZE")

      makefile = File.join(build, "Makefile")
      host, built = [File.join(@host, "Makefile"), makefile].map { |path| Mobile.jits_built(path) }
      raise "the build machine's miniruby has the JITs #{host}, the target's Ruby #{built}, so its builtins differ" unless host == built

      text = File.read(makefile)
      raise "#{makefile} has no BUILTIN_BINARY = no" unless text.match?(/^BUILTIN_BINARY = no$/)

      File.write(makefile, text.sub(/^BUILTIN_BINARY = no$/, "BUILTIN_BINARY = yes"))
      File.write(File.join(build, "GNUmakefile"), "\nbuiltin_binary.rbbin: ; @:\n", mode: "a")
    end

    # The static libruby Ruby's build made for the target beside its
    # shared one, which the subclass links into the ruby's library.
    # The JITs' static library, which rustc writes under target/, is
    # left out: libruby already holds it, as the one object defs/jit.mk
    # partly links it into (RUST_LIBOBJ).
    private def archives(build)
      ruby = Dir.glob("**/*.a", base: build).reject { |path| path.start_with?(".bundle/", "target/") || path == "libruby.a" }.sort
      raise "#{build} built no static libruby" unless ruby.any? { |path| path.match?(LIBRUBY) }

      ruby.grep(LIBRUBY).map { |path| File.join(build, path) }
    end

    # Builds libyaml, OpenSSL, and libffi, for fiddle, for +target+, once,
    # and GMP where the ruby holds it (gmp?), and returns each one's prefix
    # by name.
    private def build_dependencies(target)
      prefixes = {}
      prefixes[:libyaml] = build_autotools("libyaml", target)
      prefixes[:openssl] = build_openssl(target)
      prefixes[:libffi] = build_autotools("libffi", target, "--disable-docs", "--disable-multi-os-directory")
      prefixes[:gmp] = gmp(target).build if gmp?
      prefixes
    end

    # The options that have a compiler find the headers, and the linker the
    # libraries, of those of +deps+ whose folders configure takes no
    # option for, or doesn't hand to every step: libffi, and GMP where the
    # ruby holds it.
    private def search_options(deps, option, folder)
      deps.values_at(:libffi, :gmp).compact.map { |prefix| "#{option}#{File.join(prefix, folder)}" }.join(" ")
    end

    private def build_autotools(name, target, *options)
      prefix = File.join(@build_dir, target.name, name)
      return prefix if Dir.glob(File.join(prefix, "lib", "*.a")).any?

      source = unpack(pin(name), "#{target.name}-#{name}")
      logged("#{target.name}-#{name}-configure", "./configure", "--host=#{host_triple(target)}", "--prefix=#{prefix}",
        "--enable-static", "--disable-shared", "--with-pic", *options, chdir: source, env: environment(target))
      logged("#{target.name}-#{name}-make", "make", "-j#{Etc.nprocessors}", "install", chdir: source, env: environment(target))
      prefix
    end

    # OpenSSL with its own target for the platform, no shared library, no
    # programs, tests, or documents, and no loadable modules, from its
    # source with the platform's series of Outfit's patches (Patches).
    private def build_openssl(target)
      prefix = File.join(@build_dir, target.name, "openssl")
      return prefix if File.file?(File.join(prefix, "lib", "libssl.a"))

      source = unpack(pin("openssl"), "#{target.name}-openssl")
      Patches.apply_openssl(source, @builder.platform.name, pin("openssl").fetch("version"))
      logged("#{target.name}-openssl-configure", "./Configure", target.openssl, "no-shared", "no-tests", "no-apps", "no-docs",
        "no-module", *openssl_options(target), "--prefix=#{prefix}", "--libdir=lib", chdir: source, env: openssl_environment(target))
      logged("#{target.name}-openssl-make", "make", "-j#{Etc.nprocessors}", "build_libs", chdir: source, env: openssl_environment(target))
      logged("#{target.name}-openssl-install", "make", "install_dev", chdir: source, env: openssl_environment(target))
      prefix
    end

    # Writes the pinned CA bundle into the folder +libexec+ as cert.pem
    # (CaBundle), where a desktop ruby keeps the same bundle and
    # openssl.rb, from Outfit's patches, points OpenSSL.
    private def copy_certificates(libexec)
      certificates = pin("ca-certificates")
      CaBundle.write(@builder.fetch(certificates.fetch("url"), certificates.fetch("sha256")), File.join(libexec, "cert.pem"))
    end

    # A file in the build folder that a command's output goes to.
    private def log(name)
      FileUtils.mkdir_p(File.join(@build_dir, "logs"))
      File.join(@build_dir, "logs", "#{name}.log")
    end

    # Runs +command+ with its output in the log +name+, and when it fails,
    # prints the log's last lines before raising, since make's errors
    # come at the end of thousands of lines.
    private def logged(name, *command, chdir:, env: {})
      path = log(name)
      @builder.run(env, *command, chdir:, out: path, err: [:child, :out])
    rescue RuntimeError
      lines = File.readlines(path)
      warn lines.last(150).join
      raise
    end
  end
end
