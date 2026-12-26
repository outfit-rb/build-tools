# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/ios_slices"
require_relative "../tasks/ruby_builder"

# How each recipe builds GMP into an opt-in ruby whose license map lists
# it (RubyBuilder::Gmp), and what the ruby's source bundle says of it,
# with no compiler.
class RubyBuilderGmpTest < Minitest::Test
  SOURCES = YAML.safe_load_file(File.join(RubyBuilder::ROOT, "inputs", "sources.yml"))
  PIN = SOURCES.fetch("gmp")

  # Records the commands it is asked to run, as a builder or an Msys2.
  class Commands
    attr_reader :ran, :platform, :fetched

    def initialize(platform, opt_in: true)
      @platform = RubyBuilder.platform(platform)
      @opt_in = opt_in
      @ran = []
    end

    def opt_in? = @opt_in
    def sources = SOURCES
    def path(file) = "/msys#{file}"

    def fetch_pin(pin)
      @fetched = pin
      File.basename(pin.fetch("url"))
    end

    def run(*command, **)
      @ran << command.reject { |word| word.is_a?(Hash) }
    end
  end

  # The opt-in ruby of each platform, whose map lists GMP for it, holds
  # more than its default ruby, and is built apart.
  def test_an_opt_in_ruby_holds_more_where_the_map_lists_gmp
    %w[x86_64-linux aarch64-linux x86_64-linux-musl aarch64-linux-musl arm64-darwin x64-mingw-ucrt aarch64-mingw-ucrt ios android].each do |platform|
      assert RubyBuilder.new(platform: RubyBuilder.platform(platform), opt_in: true).recipe.opt_in_holds_more?, platform
    end
  end

  # One server's outage holds no build: GMP's download takes the pin's
  # mirrors with its URL.
  def test_gmps_download_takes_the_pins_mirrors
    Dir.mktmpdir do |dir|
      commands = Commands.new("x86_64-linux")
      RubyBuilder::Gmp.new(builder: commands, build_dir: dir).build

      refute_empty commands.fetched.fetch("mirrors")
    end
  end

  # A desktop's GMP builds through whatever runs the recipe's commands,
  # an Msys2 on Windows, with each path as its programs read it.
  def test_a_windows_gmp_builds_in_the_msys2
    Dir.mktmpdir do |dir|
      commands = Commands.new("x64-mingw-ucrt")
      RubyBuilder::Gmp.new(builder: commands, build_dir: dir, runner: commands).build

      assert_equal ["tar", "-xJf", "/msys#{File.basename(PIN.fetch('url'))}", "-C", "/msys#{dir}/gmp", "--strip-components=1", "--no-same-owner"], commands.ran.first
      assert_equal [
        "./configure",
        "--prefix=/msys#{dir}/gmp-prefix",
        "--build=x86_64-w64-mingw32",
        "--host=x86_64-w64-mingw32",
        "--enable-shared",
        "--disable-static",
        "--enable-fat",
        "CC=gcc -std=gnu17",
], commands.ran[1]
    end
  end

  # A builder whose make fails: compiling GMP's tests where +fails+ holds
  # :compile, and compiling or running them where it holds :check.
  class FailingMake < Commands
    def initialize(*fails)
      super("x64-mingw-ucrt")
      @fails = fails
    end

    def run(*command, **)
      super
      step = command.include?("TESTS=") ? :compile : (:check if command.include?("check"))
      raise "Command failed with exit 2: make" if @fails.include?(step)
    end

    def makes = ran.select { |command| command.include?("check") }
  end

  JOBS = "-j#{Etc.nprocessors}".freeze
  COMPILE = ["make", "-k", JOBS, "check", "TESTS="].freeze
  CHECK = ["make", JOBS, "check"].freeze

  def build_gmp(commands)
    Dir.mktmpdir do |dir|
      RubyBuilder::Gmp.new(builder: commands, build_dir: dir).build
    end
  end

  # GMP's tests are compiled with none run, and then make check runs
  # them, with nothing said of a compiler that did its work.
  def test_gmps_tests_compile_before_they_run
    commands = FailingMake.new
    out, = capture_io { build_gmp(commands) }

    assert_equal [COMPILE, CHECK], commands.makes
    assert_empty out
  end

  # A compiler that crashes once fails no ruby: make check compiles what
  # is missing again, and the build says that it happened.
  def test_a_test_of_gmps_that_didnt_compile_is_compiled_again
    commands = FailingMake.new(:compile)
    out, = capture_io { build_gmp(commands) }

    assert_equal [COMPILE, CHECK], commands.makes
    assert_equal "::warning::x64-mingw-ucrt: some of GMP's tests didn't compile (the compiler's output is above); compiling them once more\n", out
    assert_includes commands.ran.last, "install"
  end

  # A compile error, or a compiler that crashes every time, fails make
  # check too, and with it the ruby.
  def test_a_test_of_gmps_that_never_compiles_fails_the_build
    commands = FailingMake.new(:compile, :check)

    capture_io { assert_raises(RuntimeError) { build_gmp(commands) } }
    assert_equal [COMPILE, CHECK], commands.makes
  end

  # A test of GMP's that fails is run once: a second run could hide a
  # compiler that miscompiled GMP.
  def test_a_failing_test_of_gmps_fails_the_build_the_first_time
    commands = FailingMake.new(:check)

    assert_raises(RuntimeError) { build_gmp(commands) }
    assert_equal [COMPILE, CHECK], commands.makes
  end

  # The Windows ruby's GMP is its DLL, in bin/ beside Ruby's, and nothing
  # links to it.
  def test_a_windows_gmp_installs_its_dll_beside_rubys
    Dir.mktmpdir do |dir|
      gmp = RubyBuilder::Gmp.new(builder: Commands.new("x64-mingw-ucrt"), build_dir: dir)
      FileUtils.mkdir_p([File.join(gmp.prefix, "bin"), File.join(dir, "ruby", "bin")])
      File.write(File.join(gmp.prefix, "bin", "libgmp-10.dll"), "MZ")

      gmp.install(File.join(dir, "ruby"))

      assert_equal ["libgmp-10.dll"], Dir.children(File.join(dir, "ruby", "bin"))
    end
  end

  # A Linux ruby's GMP is its library by its soname, and the link a
  # gem's -lgmp finds it by.
  def test_a_linux_gmp_installs_its_library_and_link
    Dir.mktmpdir do |dir|
      gmp = RubyBuilder::Gmp.new(builder: Commands.new("x86_64-linux"), build_dir: dir)
      FileUtils.mkdir_p([File.join(gmp.prefix, "lib"), File.join(dir, "ruby", "lib")])
      File.write(File.join(gmp.prefix, "lib", "libgmp.so.10"), "\x7fELF")

      gmp.install(File.join(dir, "ruby"))

      assert_equal "\x7fELF", File.read(File.join(dir, "ruby", "lib", "libgmp.so"))
      assert_equal "libgmp.so.10", File.readlink(File.join(dir, "ruby", "lib", "libgmp.so"))
    end
  end

  # Stands in for a Gmp: what it was asked to do, and its prefix.
  class FakeGmp
    attr_reader :done

    def initialize = @done = []
    def prefix = "/gmp"
    def build = @done << :build
    def install(prefix) = @done << [:install, prefix]
  end

  # The musl opt-in ruby builds GMP before Ruby, which configure finds
  # there, and installs it into Ruby's prefix after.
  def test_the_musl_opt_in_rubys_ruby_links_gmp
    musl = RubyBuilder::Musl.new(builder: Commands.new("x86_64-linux-musl"), build_dir: "/b")
    gmp = FakeGmp.new
    musl.define_singleton_method(:gmp) { gmp }
    musl.define_singleton_method(:ruby_build) { Struct.new(:call).new("/prefix") }

    assert_equal "/prefix", musl.__send__(:unpack_ruby)
    assert_equal [:build, [:install, "/prefix"]], gmp.done
    assert_equal "/b/gmp-prefix", RubyBuilder::Musl.new(builder: Commands.new("x86_64-linux-musl"), build_dir: "/b").__send__(:gmp).prefix
  end

  # The Windows opt-in ruby builds GMP in the MSYS2 before Ruby, and puts
  # its DLL into the Ruby's bin/ after.
  def test_the_windows_opt_in_rubys_ruby_builds_gmp_first
    windows_ruby = RubyBuilder::WindowsRuby.new(builder: Commands.new("x64-mingw-ucrt"), build_dir: "/b", readers: nil)
    gmp = FakeGmp.new
    windows_ruby.define_singleton_method(:gmp) { gmp }
    windows_ruby.instance_variable_get(:@msys2).define_singleton_method(:install) { nil }
    %i[install_rust forget_libraries strip_debug check_imports].each { |step| windows_ruby.define_singleton_method(step) { |*| nil } }
    given = nil
    build = RubyBuilder::RubyBuild
    build.define_singleton_method(:new) do |**options|
      given = options
      Struct.new(:call).new("/prefix")
    end
    begin
      windows_ruby.tree
    ensure
      build.singleton_class.remove_method(:new)
    end

    assert_equal [:build, [:install, "/prefix"]], gmp.done
    assert_equal [["/gmp"], true], given.values_at(:library_paths, :gmp)
  end

  # The Windows opt-in ruby's Ruby is configured with GMP from its
  # prefix, and its DLL goes into the Ruby's bin/.
  def test_the_windows_opt_in_rubys_ruby_links_gmp
    Dir.mktmpdir do |dir|
      windows_ruby = RubyBuilder::WindowsRuby.new(builder: Commands.new("x64-mingw-ucrt"), build_dir: dir, readers: nil)
      gmp = windows_ruby.gmp

      assert_predicate windows_ruby, :gmp?
      assert_equal File.join(dir, "ruby-build", "gmp-prefix"), gmp.prefix
      refute_predicate RubyBuilder::WindowsRuby.new(builder: Commands.new("x64-mingw-ucrt", opt_in: false), build_dir: dir, readers: nil), :gmp?
    end
  end

  # Each desktop recipe runs its ruby, as a computer runs it, and fails
  # unless its Ruby uses GMP where the map has it hold GMP, and only there.
  def test_each_desktop_ruby_is_checked_for_gmp
    version = "GMP #{PIN.fetch('version')}"
    [["x86_64-linux-musl", true, version], ["x86_64-linux-musl", false, "none"]].each do |platform, opt_in, answer|
      commands = Commands.new(platform, opt_in:)
      commands.define_singleton_method(:capture) { |*command| (@asked = command) && answer }
      RubyBuilder::Musl.new(builder: commands, build_dir: "/b").check_gmp("/stage")
      assert_equal [{}, "/stage/bin/ruby"], commands.instance_variable_get(:@asked).first(2)
    end
    commands = Commands.new("x64-mingw-ucrt")
    commands.define_singleton_method(:capture) { |*command| (@asked = command) && "none" }
    windows_ruby = RubyBuilder::WindowsRuby.new(builder: commands, build_dir: "/b", readers: nil)
    error = assert_raises(RuntimeError) { windows_ruby.check_gmp("/stage") }
    assert_equal "/stage/bin/ruby.exe has none for Integer::GMP_VERSION, not #{version}", error.message
    assert_equal "/stage/bin", commands.instance_variable_get(:@asked).first.fetch("PATH").split(File::PATH_SEPARATOR).first
  end

  # GMP builds for a family's generic processor, not the building
  # computer's, and only on x86_64 picks code for the processor as it loads.
  def test_each_arm64_gmp_builds_for_a_generic_arm64
    {
      "aarch64-linux" => ["aarch64-unknown-linux-gnu", "gcc -std=gnu17", []],
      "aarch64-linux-musl" => ["aarch64-unknown-linux-musl", "gcc -std=gnu17", []],
      "aarch64-mingw-ucrt" => ["aarch64-w64-mingw32", "clang -std=gnu17", ["--disable-assembly", "lt_cv_sys_max_cmd_len=32000"]],
    }.each do |platform, (host, cc, more)|
      assert_equal ["--prefix=/p", "--build=#{host}", "--host=#{host}", "--enable-shared", "--disable-static", *more, "CC=#{cc}"],
        RubyBuilder::Gmp.configure_options(RubyBuilder::Gmp::TARGETS.fetch(platform), "/p"), platform
    end
  end

  # The source bundle says how each ruby's GMP was built, and how to
  # replace it.
  def test_the_build_text_gives_each_platforms_build_and_replacement
    mac = RubyBuilder::Gmp.build_text("arm64-darwin", PIN, origin: "https://example.com/run")

    assert_includes mac, "  MACOSX_DEPLOYMENT_TARGET=26.0 ./configure --prefix=PREFIX --build=aarch64-apple-darwin --host=aarch64-apple-darwin " \
      "--enable-shared --disable-static CC=clang\n  make\n  make check\n  make install\n"
    assert_includes mac, "copy\nPREFIX/lib/libgmp.10.dylib over the ruby's lib/libgmp.10.dylib."
  end

  # A phone's ruby holds a GMP for each of its targets, each built apart,
  # and its text says how each is built, with none of GMP's tests, which
  # the building computer can't run, and what the app does with it.
  def test_the_build_text_of_a_phones_ruby_gives_each_targets_build_and_replacement
    ios, android = %w[ios android].map { |platform| RubyBuilder::Gmp.build_text(platform, PIN, origin: "https://example.com/run") }

    assert_includes ios, "OutfittedRuby.xcframework/ios-arm64/lib/libgmp.dylib in Outfit's ios opt-in ruby is GMP #{PIN.fetch('version')}"
    assert_includes ios, "  MACOSX_DEPLOYMENT_TARGET=26.0 ./configure --prefix=PREFIX --host=aarch64-apple-darwin --enable-shared --disable-static " \
      "CC=\"xcrun --sdk iphonesimulator clang -target arm64-apple-ios15.0-simulator\"\n  make\n  make install\n" \
      "  install_name_tool -id @rpath/OutfittedRubyGMP.framework/OutfittedRubyGMP PREFIX/lib/libgmp.10.dylib\n  strip -x PREFIX/lib/libgmp.10.dylib\n"
    assert_includes ios, "copy\nPREFIX/lib/libgmp.10.dylib over the ruby's OutfittedRuby.xcframework/ios-arm64-simulator/lib/libgmp.dylib."
    assert_includes android, "copy\nPREFIX/lib/libgmp.so over the ruby's jni/arm64-v8a/libgmp.so of OutfittedRuby.aar."
    assert_includes android, "  ./configure --prefix=PREFIX --host=x86_64-linux-android --enable-shared --disable-static --enable-fat CC=x86_64-linux-android34-clang " \
      "AR=llvm-ar NM=llvm-nm RANLIB=llvm-ranlib STRIP=llvm-strip LDFLAGS=-Wl,-z,max-page-size=16384\n  make\n  make install\n" \
      "  llvm-strip --strip-unneeded PREFIX/lib/libgmp.so\n"
  end

  # The text describes the copies the ruby holds, which are those of the
  # slices its license map lists.
  def test_the_build_text_of_an_ios_ruby_gives_visionos_gmp_where_the_map_lists_its_slices
    text = -> (*slices) { RubyBuilder::Gmp.build_text("ios", PIN, origin: "https://example.com/run", map: IosSlices.map(*slices)) }

    refute_includes text.call(*IosSlices::IOS), "xros"
    assert_includes text.call(*IosSlices::IOS, *IosSlices::VISIONOS), "CC=\"xcrun --sdk xros clang -target arm64-apple-xros1.0\"\n"
    assert_includes text.call(*IosSlices::IOS, *IosSlices::VISIONOS), "over the ruby's OutfittedRuby.xcframework/xros-arm64-simulator/lib/libgmp.dylib."
  end

  def test_the_build_text_of_a_visionos_ruby_is_of_visionos_alone
    text = RubyBuilder::Gmp.build_text("visionos", PIN, origin: "https://example.com/run")

    assert_includes text, "OutfittedRuby.xcframework/xros-arm64/lib/libgmp.dylib in Outfit's visionos opt-in ruby is GMP"
    assert_includes text, "visionOS loads it only signed"
    refute_match(/iOS loads|iphone/, text.gsub("visionOS", ""))
  end

  # A phone's GMP is cross-compiled with its target's tools, whose folder
  # the recipe puts on PATH, and its library is finished once installed.
  def test_a_phones_gmp_builds_for_its_target_with_no_test_run
    Dir.mktmpdir do |dir|
      commands = Commands.new("android")
      gmp = RubyBuilder::Gmp.new(builder: commands, build_dir: dir, target: RubyBuilder::Gmp::PHONES.fetch("aarch64-linux-android"), env: { "PATH" => "/ndk" })

      assert_equal File.join(dir, "gmp-prefix"), gmp.build
      assert_equal File.join(dir, "gmp-prefix", "lib", "libgmp.so"), gmp.library
      refute(commands.ran.any? { |command| command.include?("check") })
      assert_equal ["llvm-strip", "--strip-unneeded", "/msys#{gmp.library}"], commands.ran.last
    end
  end
end
