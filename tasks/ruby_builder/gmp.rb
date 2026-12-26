# frozen_string_literal: true

require "etc"
require "fileutils"
require "yaml"

class RubyBuilder
  # GMP, the GNU Multiple Precision Arithmetic Library, which Ruby's
  # bignum.c calls for multiplication, division, and conversion to and
  # from strings of Integers above some 20 words, when Ruby's configure
  # finds it (USE_GMP), and whose version Integer::GMP_VERSION then holds. GMP is
  # LGPL-3.0-or-later OR GPL-2.0-or-later, which licensing.md allows only
  # in an opt-in ruby, so a ruby holds it as a shared library of its own,
  # which whoever receives the ruby can replace, built from the pin gmp
  # of inputs/sources.yml, shared and not static, into a prefix of its
  # own.
  class Gmp
    # The pin of inputs/sources.yml, and the source of the license map's
    # entries that describe GMP.
    PIN = "gmp"

    # How GMP is built for one platform's ruby, or for one target of a
    # phone's, and where the ruby holds it, which the source bundle's
    # BUILD.txt gives (LicenseAudit::SourceBundle): the +host+ GMP's
    # configure builds for, the C compiler +cc+ it builds with, the
    # variables of +env+, the +library+'s path in the ruby, and the +link+
    # beside it that a gem's -lgmp finds it by, or nil where the ruby
    # holds none, the computer that +built+ it, and how the ruby +loads+
    # it.
    #
    # Where the building computer can't run what it builds for (not
    # +native+), configure cross-compiles, and GMP's tests don't run;
    # +tools+ are the variables that give configure the target's tools and
    # the linker's flags, +installed+ is the library's path in GMP's
    # prefix where the ruby holds it under another, and +finish+ the
    # commands that change the installed library, run in GMP's prefix.
    # +options+ are what configure takes beside what it takes for every
    # target.
    class Target < Data.define(:host, :cc, :env, :library, :link, :built, :loads, :native, :tools, :installed, :finish, :options)
      def self.new(library:, link: nil, env: {}, native: true, tools: [], installed: library, finish: [], options: [], **)
        super
      end
    end

    # The configure of GMP's pinned release checks each compiler with a
    # function it declares with no parameters and calls with six
    # arguments, which C23, GCC 15's default, refuses, so that configure
    # finds no working compiler; GCC builds it as C17 instead, and so does
    # clang on ARM64 Windows.
    GCC = "gcc -std=gnu17"

    # Each platform whose ruby GMP builds for. The host is a family's
    # generic processor, so that the library runs on every processor of
    # the family, where GMP's configure would take the building computer's
    # own (config.guess) and tune for it alone; on x86_64, --enable-fat
    # (Gmp.configure_options) has GMP pick its code for the processor it
    # finds as it loads.
    TARGETS = begin
      linux = Target.new(host: "x86_64-pc-linux-gnu", cc: GCC, library: "lib/libgmp.so.10", link: "lib/libgmp.so",
        built: "in PyPA's manylinux_2_28 image (AlmaLinux 8) with the GCC of its gcc-toolset",
        loads: "lib/libruby.so loads it from there by its RPATH, $ORIGIN, and bin/ruby by its RPATH, $ORIGIN/../lib; both need it by its " \
          "soname, libgmp.so.10, which every release of GMP 6 has")
      musl = linux.with(host: "x86_64-pc-linux-musl",
        built: "in Alpine Linux 3.24 (Docker Hub's ruby:4.1.0-preview1-alpine3.24), with its GCC",
        loads: "lib/libruby.so loads it from there by its RUNPATH, $ORIGIN, and bin/ruby by its RUNPATH, $ORIGIN/../lib; both need it by its " \
          "soname, libgmp.so.10, which every release of GMP 6 has")
      windows = Target.new(host: "x86_64-w64-mingw32", cc: GCC, library: "bin/libgmp-10.dll",
        built: "in MSYS2's UCRT64 environment, with its GCC, as outfit-rb/build-tools' inputs/sources.yml pins MSYS2's packages",
        loads: "Ruby's DLL in bin/ imports it by that name, which Windows finds in the folder of ruby.exe, or of the program beside it that " \
          "loads Ruby's DLL")
      # GMP's arm64 assembly takes its tables' addresses with ELF's :got:
      # relocations, which a COFF object cannot hold, so ARM64 Windows
      # compiles GMP's C alone, as MSYS2's own GMP does there. And the
      # libtool of GMP's release links a long list of objects through a
      # linker script of GNU ld's, which LLVM's lld cannot read, where
      # the list is longer than the 8192 bytes libtool allows on Windows;
      # a process's command line holds 32767, so it links them by name.
      {
        "x86_64-linux" => linux,
        "aarch64-linux" => linux.with(host: "aarch64-unknown-linux-gnu"),
        "x86_64-linux-musl" => musl,
        "aarch64-linux-musl" => musl.with(host: "aarch64-unknown-linux-musl"),
        "x64-mingw-ucrt" => windows,
        "aarch64-mingw-ucrt" => windows.with(host: "aarch64-w64-mingw32", cc: "clang -std=gnu17",
          built: "in MSYS2's CLANGARM64 environment, with its clang, as outfit-rb/build-tools' inputs/sources.yml pins MSYS2's packages",
          options: ["--disable-assembly", "lt_cv_sys_max_cmd_len=32000"]),
        "arm64-darwin" => Target.new(host: "aarch64-apple-darwin", cc: "clang", env: { "MACOSX_DEPLOYMENT_TARGET" => Outfit::Platform::MACOS_MINIMUM },
          library: "lib/libgmp.10.dylib", link: "lib/libgmp.dylib", built: "on macOS, with Xcode's clang",
          loads: "Ruby's library in lib/ loads it from there as @rpath/libgmp.10.dylib, by its run path, @loader_path; Apple's linker signs " \
            "the library it links, which macOS needs on Apple silicon"),
      }.freeze
    end

    # What an app's build makes of the GMP of an iOS or a visionOS ruby: a
    # framework of this name, since each system loads a dynamic library in an app only from a
    # framework's binary. The ruby's outfit.links lists it with the path of
    # the library in a slice, as it lists each extension, so an app's build
    # makes the framework as it makes theirs, and Ruby's framework loads it
    # by INSTALL_NAME.
    FRAMEWORK = "OutfittedRubyGMP"
    INSTALL_NAME = "@rpath/#{FRAMEWORK}.framework/#{FRAMEWORK}".freeze

    # The Android ruby's GMP, and the name libruby.so needs it by: GMP's
    # libtool gives a library for Android no version, and Android's
    # package installer extracts only libraries named lib*.so.
    ANDROID_LIBRARY = "libgmp.so"

    # How GMP is built for each target of a phone's ruby, by the target's
    # name (Mobile::Target): cross-compiled, with the NDK's tools, which
    # the build puts on PATH, or with Xcode's, each target's compiler
    # giving the oldest system it runs on.
    #
    # GMP's libtool links a library for an Apple system whose name
    # gives no version, with MACOSX_DEPLOYMENT_TARGET unset, as macOS
    # 10.0's: in a flat namespace, where the library's symbols are any
    # image's. It reads that variable for nothing else, and clang takes
    # the system it compiles for from -target.
    PHONES = {
      **Mobile::PLATFORMS.fetch("ios").targets.to_h do |phone|
        [
          phone.name,
          Target.new(host: "aarch64-apple-darwin", cc: "xcrun --sdk #{phone.sdk} clang -target #{phone.triple}",
            env: { "MACOSX_DEPLOYMENT_TARGET" => Outfit::Platform::MACOS_MINIMUM }, native: false,
            installed: "lib/libgmp.10.dylib", library: "#{phone.prefix}lib/libgmp.dylib",
            finish: [%W[install_name_tool -id #{INSTALL_NAME}], %w[strip -x]], built: "on macOS, with Xcode's clang",
            loads: "An app's build makes the framework #{FRAMEWORK} of it, as the slice's outfit.links lists it, and OutfittedRuby.framework " \
              "loads it from there as #{INSTALL_NAME}, when the app starts; #{phone.system.name} loads it only signed, as Xcode signs what an app embeds"),
]
      end,
      **Mobile::PLATFORMS.fetch("android").targets.to_h do |phone|
        [
          phone.name,
          Target.new(host: phone.triple, cc: "#{phone.triple}#{Mobile::ANDROID_API}-clang", native: false,
            tools: %W[AR=llvm-ar NM=llvm-nm RANLIB=llvm-ranlib STRIP=llvm-strip LDFLAGS=-Wl,-z,max-page-size=#{Android::PAGE}],
            installed: "lib/#{ANDROID_LIBRARY}", library: "jni/#{phone.abi}/#{ANDROID_LIBRARY} of OutfittedRuby.aar",
            finish: [%w[llvm-strip --strip-unneeded]], built: "with the NDK that outfit-rb/build-tools' inputs/sources.yml pins, its LLVM's bin folder on PATH",
            loads: "Android's package installer puts it beside libruby.so, in the app's folder of native libraries, and libruby.so loads it from " \
              "there by its RUNPATH, $ORIGIN, in the app and in each program the app starts"),
]
      end,
    }.freeze

    # GMP's configure options beside its prefix and target: a shared
    # library and no static one, which no file of a ruby could link
    # without holding GMP's code.
    OPTIONS = %w[--enable-shared --disable-static].freeze

    # How GMP is built for each library the ruby of the platform named
    # +platform+ holds: one, or a phone's one for each of the targets that
    # the license map +map+ has it hold.
    def self.targets(platform, map: YAML.safe_load_file(LicenseAudit::MAP))
      phone = Mobile::PLATFORMS[platform]
      phone ? phone.held(map:).targets.map { |target| PHONES.fetch(target.name) } : [TARGETS.fetch(platform)]
    end

    # Whether the ruby of the platform named +platform+, or with +opt_in+
    # its opt-in ruby, holds GMP: whether the license map +map+ lists an
    # entry built from GMP's pin for that ruby (LicenseAudit.entries). An
    # entry for an opt-in ruby records a person's judgment that GMP is
    # worth its license's burden there, which no build can make, so a
    # caller's map that doesn't list GMP builds none.
    def self.held?(platform, opt_in:, map: YAML.safe_load_file(LicenseAudit::MAP))
      LicenseAudit.entries(map, platform, opt_in:).any? { |entry| entry["source"] == PIN }
    end

    # What GMP's configure takes for +target+, with the prefix +prefix+.
    def self.configure_options(target, prefix)
      [
        "--prefix=#{prefix}",
        *("--build=#{target.host}" if target.native),
        "--host=#{target.host}",
        *OPTIONS,
        *("--enable-fat" if target.host.start_with?("x86_64-")),
        *target.options,
        "CC=#{target.cc}",
        *target.tools,
]
    end

    # The commands that build GMP for +target+: configure, make, its
    # tests, the install, and what finishes the library.
    def self.steps(target)
      configure = command([*target.env.map { |name, value| "#{name}=#{value}" }, "./configure", *configure_options(target, "PREFIX")])
      [configure, "make", *("make check" if target.native), "make install", *target.finish.map { |words| command([*words, "PREFIX/#{target.installed}"]) }]
    end

    # +words+ as a shell runs them: the value of a NAME=VALUE word that
    # holds a space in double quotes.
    def self.command(words)
      words.map { |word| word.match?(/\s/) ? word.sub(/=(.*)\z/, '="\\1"') : word }.join(" ")
    end

    # How whoever receives the ruby of the platform named +platform+
    # builds GMP from the tarball of +pin+ as the ruby's build did, and
    # replaces each of the ruby's copies, those of the targets that the
    # license map +map+ gives it, for its source bundle's BUILD.txt, with
    # +origin+ the URL of the build.
    def self.build_text(platform, pin, origin:, map: YAML.safe_load_file(LicenseAudit::MAP))
      targets(platform, map:).map { |target| target_text(platform, target, pin, origin) }.join("\n")
    end

    private_class_method def self.target_text(platform, target, pin, origin)
      tarball = File.basename(pin.fetch("url"))
      steps = ["tar -xJf #{tarball}", "cd #{File.basename(tarball, '.tar.xz')}", *steps(target)]
      lines = [
        "#{target.library} in Outfit's #{platform} opt-in ruby is GMP #{pin.fetch('version')},",
        "built from #{tarball} (SHA-256 #{pin.fetch('sha256')},",
        "from #{pin.fetch('url')}) by",
        "outfit-rb/build-tools' tasks/ruby_builder.rb",
        "(RubyBuilder::Gmp), in the build at",
        "#{origin},",
        "#{target.built}:",
        "",
        *steps.map { |step| "  #{step}" },
        "",
        "To replace it, build GMP (modified or not) the same way and copy",
        "PREFIX/#{target.installed} over the ruby's #{target.library}.",
        "#{target.loads}.",
      ]
      lines.map { |line| "#{line}\n" }.join
    end

    # Fails unless the Ruby whose program is +ruby+, run by +builder+
    # with the variables of +env+, holds GMP's pinned version in
    # Integer::GMP_VERSION where the ruby holds GMP (+held+), and has no
    # such constant where it doesn't. Ruby's configure goes on without GMP
    # when it can't link it (AC_SEARCH_LIBS), and only bignum.c's USE_GMP,
    # which defines the constant, says whether Ruby's arithmetic calls it.
    def self.check(builder, ruby, held:, env: {})
      found = builder.capture(env, ruby, "-e", "print defined?(Integer::GMP_VERSION) ? Integer::GMP_VERSION : 'none'")
      expected = version(builder.sources, held:)
      raise "#{ruby} has #{found} for Integer::GMP_VERSION, not #{expected}" unless found == expected
    end

    # What Integer::GMP_VERSION holds in a ruby built from the pins
    # +sources+ that holds GMP (+held+), or "none" for one that doesn't.
    def self.version(sources, held:)
      held ? "GMP #{sources.fetch(PIN).fetch('version')}" : "none"
    end

    # +builder+ fetches the pin, and +runner+ runs each step in
    # +build_dir+ and gives each path as its programs read it: the builder
    # itself, or an Msys2. +target+ is how GMP is built (Target), by
    # default for the builder's platform, and +env+ holds variables that
    # the steps need on this computer alone, such as a PATH.
    def initialize(builder:, build_dir:, runner: builder, target: nil, env: {})
      @builder = builder
      @build_dir = build_dir
      @runner = runner
      @target = target
      @env = env
    end

    # Builds GMP from its pin, checks it with its own tests (make check)
    # where the computer can run them, installs it into #prefix, and
    # returns the prefix.
    def build
      pin = @builder.sources.fetch(PIN)
      tarball = @builder.fetch_pin(pin)
      source = File.join(@build_dir, "gmp")
      env = target.env.merge(@env)
      FileUtils.rm_rf([source, prefix])
      FileUtils.mkdir_p(source)
      @runner.run("tar", "-xJf", @runner.path(tarball), "-C", @runner.path(source), "--strip-components=1", "--no-same-owner", chdir: source)
      @runner.run(env, "./configure", *Gmp.configure_options(target, @runner.path(prefix)), chdir: source)
      @runner.run(env, "make", "-j#{Etc.nprocessors}", chdir: source)
      # GMP's manual asks for its tests after every build: a compiler that
      # miscompiles GMP's code would otherwise go unnoticed. A phone's runs
      # large arithmetic in the check's app instead (RubySpec::Phone).
      check_with_its_tests(source, env) if target.native
      @runner.run(env, "make", "install", chdir: source)
      target.finish.each { |words| @runner.run(env, *words, @runner.path(library), chdir: source) }
      prefix
    end

    # The prefix GMP is installed into.
    def prefix
      File.join(@build_dir, "gmp-prefix")
    end

    # The library GMP's build installed into #prefix.
    def library
      File.join(prefix, target.installed)
    end

    # Copies the library from #prefix into the Ruby installed at +ruby+,
    # at the path the ruby holds it at, which is the name the Ruby links
    # it by, with the link a gem's -lgmp finds it by.
    def install(ruby)
      FileUtils.cp(library, File.join(ruby, target.library))
      FileUtils.ln_sf(File.basename(target.library), File.join(ruby, target.link)) if target.link
    end

    # Compiles GMP's tests (an empty TESTS has make check run none), and
    # then has make check compile whatever is still missing and run them.
    # A compiler on GitHub's Windows runners has crashed on a file that it
    # compiled in other builds (docs/contributors/design/rubies.md), so a
    # file that didn't compile is compiled a second time, and -k leaves no
    # file for that second time to compile first. The tests run only in
    # the second command, so none that fails is run again.
    private def check_with_its_tests(source, env)
      jobs = "-j#{Etc.nprocessors}"
      begin
        @runner.run(env, "make", "-k", jobs, "check", "TESTS=", chdir: source)
      rescue RuntimeError
        puts "::warning::#{@builder.platform}: some of GMP's tests didn't compile (the compiler's output is above); compiling them once more"
      end
      @runner.run(env, "make", jobs, "check", chdir: source)
    end

    # How GMP is built: the Target given, or the builder's platform's.
    private def target
      @target ||= TARGETS.fetch(@builder.platform.name)
    end
  end
end
