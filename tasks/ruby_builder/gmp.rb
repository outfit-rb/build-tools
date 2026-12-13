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

    # How GMP is built for one platform's ruby, and where the ruby holds
    # it, which the source bundle's BUILD.txt gives (LicenseAudit::SourceBundle):
    # the +host+ GMP's configure builds for, the C compiler +cc+ it
    # builds with, the variables of +env+, the +library+'s path in the
    # ruby, and the +link+ beside it that a gem's -lgmp finds it by, or
    # nil where the ruby holds none, the computer that +built+ it, and how
    # the ruby +loads+ it.
    Target = Data.define(:host, :cc, :env, :library, :link, :built, :loads)

    # The configure of GMP's pinned release checks each compiler with a
    # function it declares with no parameters and calls with six
    # arguments, which C23, GCC 15's default, refuses, so that configure
    # finds no working compiler; GCC builds it as C17 instead.
    GCC = "gcc -std=gnu17"

    # Each platform whose ruby GMP builds for. The host is a family's
    # generic processor, so that the library runs on every processor of
    # the family, where GMP's configure would take the building computer's
    # own (config.guess) and tune for it alone; on x86_64, --enable-fat
    # (Gmp.configure_options) has GMP pick its code for the processor it
    # finds as it loads.
    TARGETS = {
      "x86_64-linux" => Target.new(host: "x86_64-pc-linux-gnu", cc: GCC, env: {}, library: "lib/libgmp.so.10", link: "lib/libgmp.so",
        built: "in PyPA's manylinux_2_28 image (AlmaLinux 8) with the GCC of its gcc-toolset",
        loads: "lib/libruby.so loads it from there by its RPATH, $ORIGIN, and bin/ruby by its RPATH, $ORIGIN/../lib; both need it by its " \
          "soname, libgmp.so.10, which every release of GMP 6 has"),
      "x86_64-linux-musl" => Target.new(host: "x86_64-pc-linux-musl", cc: GCC, env: {}, library: "lib/libgmp.so.10", link: "lib/libgmp.so",
        built: "in Alpine Linux 3.24 (Docker Hub's ruby:4.1.0-preview1-alpine3.24), with its GCC",
        loads: "lib/libruby.so loads it from there by its RUNPATH, $ORIGIN, and bin/ruby by its RUNPATH, $ORIGIN/../lib; both need it by its " \
          "soname, libgmp.so.10, which every release of GMP 6 has"),
      "x64-mingw-ucrt" => Target.new(host: "x86_64-w64-mingw32", cc: GCC, env: {}, library: "bin/libgmp-10.dll", link: nil,
        built: "in MSYS2's UCRT64 environment, with its GCC, as outfit-rb/build-tools' inputs/sources.yml pins MSYS2's packages",
        loads: "Ruby's DLL in bin/ imports it by that name, which Windows finds in the folder of ruby.exe, or of the program beside it that " \
          "loads Ruby's DLL"),
      "arm64-darwin" => Target.new(host: "aarch64-apple-darwin", cc: "clang", env: { "MACOSX_DEPLOYMENT_TARGET" => Outfit::Platform::MACOS_MINIMUM },
        library: "lib/libgmp.10.dylib", link: "lib/libgmp.dylib", built: "on macOS, with Xcode's clang",
        loads: "Ruby's library in lib/ loads it from there as @rpath/libgmp.10.dylib, by its run path, @loader_path; Apple's linker signs " \
          "the library it links, which macOS needs on Apple silicon"),
    }.freeze

    # GMP's configure options beside its prefix and target: a shared
    # library and no static one, which no file of a ruby could link
    # without holding GMP's code.
    OPTIONS = %w[--enable-shared --disable-static].freeze

    # Whether the ruby of the platform named +platform+, or with +opt_in+
    # its opt-in ruby, holds GMP: whether the license map +map+ lists an
    # entry built from GMP's pin for that ruby (LicenseAudit.entries). An
    # entry for an opt-in ruby records a person's judgment that GMP is
    # worth its license's burden there, which no build can make, so a
    # caller's map that doesn't list GMP builds none.
    def self.held?(platform, opt_in:, map: YAML.safe_load_file(LicenseAudit::MAP))
      LicenseAudit.entries(map, platform, opt_in:).any? { |entry| entry["source"] == PIN }
    end

    # What GMP's configure takes for the ruby of the platform named
    # +platform+, with the prefix +prefix+.
    def self.configure_options(platform, prefix)
      target = TARGETS.fetch(platform)
      [
        "--prefix=#{prefix}",
        "--build=#{target.host}",
        "--host=#{target.host}",
        *OPTIONS,
        *("--enable-fat" if target.host.start_with?("x86_64-")),
        "CC=#{target.cc}",
]
    end

    # The commands that build GMP for the ruby of the platform named
    # +platform+, as Target +target+ says: configure, make, its tests,
    # and the install.
    def self.configure_steps(platform, target)
      configure = command([*target.env.map { |name, value| "#{name}=#{value}" }, "./configure", *configure_options(platform, "PREFIX")])
      [configure, "make", "make check", "make install"]
    end

    # +words+ as a shell runs them: the value of a NAME=VALUE word that
    # holds a space in double quotes.
    def self.command(words)
      words.map { |word| word.match?(/\s/) ? word.sub(/=(.*)\z/, '="\\1"') : word }.join(" ")
    end

    # How whoever receives the ruby of the platform named +platform+
    # builds GMP from the tarball of +pin+ as the ruby's build did, and
    # replaces the ruby's copy, for its source bundle's BUILD.txt, with
    # +origin+ the URL of the build.
    def self.build_text(platform, pin, origin:)
      target = TARGETS.fetch(platform)
      tarball = File.basename(pin.fetch("url"))
      steps = ["tar -xJf #{tarball}", "cd #{File.basename(tarball, '.tar.xz')}", *configure_steps(platform, target)]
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
        "PREFIX/#{target.library} over the ruby's #{target.library}.",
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
      expected = held ? "GMP #{builder.sources.fetch(PIN).fetch('version')}" : "none"
      raise "#{ruby} has #{found} for Integer::GMP_VERSION, not #{expected}" unless found == expected
    end

    # +builder+ fetches the pin, and +runner+ runs each step in
    # +build_dir+ and gives each path as its programs read it: the builder
    # itself, or an Msys2.
    def initialize(builder:, build_dir:, runner: builder)
      @builder = builder
      @build_dir = build_dir
      @runner = runner
    end

    # Builds GMP from its pin, checks it with its own tests (make check),
    # installs it into #prefix, and returns the prefix.
    def build
      pin = @builder.sources.fetch(PIN)
      tarball = @builder.fetch(pin.fetch("url"), pin.fetch("sha256"))
      source = File.join(@build_dir, "gmp")
      env = TARGETS.fetch(@builder.platform.name).env
      FileUtils.rm_rf([source, prefix])
      FileUtils.mkdir_p(source)
      @runner.run("tar", "-xJf", @runner.path(tarball), "-C", @runner.path(source), "--strip-components=1", "--no-same-owner", chdir: source)
      @runner.run(env, "./configure", *Gmp.configure_options(@builder.platform.name, @runner.path(prefix)), chdir: source)
      @runner.run(env, "make", "-j#{Etc.nprocessors}", chdir: source)
      # GMP's manual asks for its tests after every build: a compiler that
      # miscompiles GMP's code would otherwise go unnoticed.
      @runner.run(env, "make", "-j#{Etc.nprocessors}", "check", chdir: source)
      @runner.run(env, "make", "install", chdir: source)
      prefix
    end

    # The prefix GMP is installed into.
    def prefix
      File.join(@build_dir, "gmp-prefix")
    end

    # Copies the library from #prefix into the Ruby installed at +ruby+,
    # at the path the ruby holds it at, which is the name the Ruby links
    # it by, with the link a gem's -lgmp finds it by.
    def install(ruby)
      target = TARGETS.fetch(@builder.platform.name)
      FileUtils.cp(File.join(prefix, target.library), File.join(ruby, target.library))
      FileUtils.ln_sf(File.basename(target.library), File.join(ruby, target.link)) if target.link
    end
  end
end
