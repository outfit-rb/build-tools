# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/ios_slices"
require_relative "../tasks/ruby_builder"

# The parts of the mobile rubies that need no Xcode or NDK:
# their names and targets, their pins, their release assets, the edits
# they make to Ruby's source, and how Ruby's bundled gems with C
# extensions stay gems. These tests build no ruby and start no simulator
# or emulator; a caller's run of rubies.yml builds the real ones.
class MobileRubyTest < Minitest::Test
  def mobile(name)
    RubyBuilder.platform(name)
  end

  def test_ios_visionos_and_android_are_rubies_of_a_target_for_each_slice_or_abi
    assert_equal %w[ios visionos android], RubyBuilder::Mobile::PLATFORMS.keys
    assert_equal %w[arm64-ios arm64-ios-simulator], mobile("ios").targets.map(&:name)
    assert_equal %w[arm64-visionos arm64-visionos-simulator], mobile("visionos").targets.map(&:name)
    assert_equal %w[arm64-ios arm64-ios-simulator arm64-visionos arm64-visionos-simulator], RubyBuilder::Mobile::PLATFORMS.fetch("ios").targets.map(&:name)
    assert_equal %w[aarch64-linux-android x86_64-linux-android], mobile("android").targets.map(&:name)
    assert_equal "ios", mobile("ios").to_s
    refute_predicate mobile("android"), :windows?
  end

  # A caller can ask for visionOS with a map from before the platform.
  def test_a_map_that_lacks_a_platform_that_is_asked_for_says_so
    error = assert_raises(RuntimeError) { RubyBuilder::Mobile::PLATFORMS.fetch("visionos").held(map: IosSlices.map(*IosSlices::IOS)) }

    assert_equal "inputs/licenses.yml has no visionos among its platforms, which its rubies need", error.message
  end

  # iOS's rubies come of the same commands, files, and inputs whether or not
  # there is a visionOS: no target, SDK, or compiler of its is among them.
  def test_nothing_of_visionos_reaches_an_ios_ruby
    ios = RubyBuilder.new(platform: mobile("ios"))

    assert_equal ["ios"], mobile("ios").targets.map { |target| target.system.name.downcase }.uniq
    assert_empty RubyBuilder::Key.probes(mobile("ios"), cc: "cc").flatten.grep(/xr/)
    assert_equal %w[ios-arm64 ios-arm64-simulator], RubyBuilder::Gmp.build_text("ios", ios.sources.fetch("gmp"), origin: "o").scan(%r{(?<=over the ruby's OutfittedRuby\.xcframework/)[^/]+})
  end

  # A caller's license map lists the slices of its iOS ruby, so a caller
  # whose map lists none for visionOS builds what it did before Outfit had
  # one.
  def test_an_ios_ruby_holds_the_slices_that_the_license_map_lists
    assert_equal %w[arm64-ios arm64-ios-simulator], IosSlices.ruby(*IosSlices::IOS).targets.map(&:name)
    assert_equal RubyBuilder::Mobile::PLATFORMS.fetch("ios"), IosSlices.ruby(*IosSlices::VISIONOS, *IosSlices::IOS)
    assert_equal %w[arm64-visionos arm64-visionos-simulator], IosSlices.ruby(*IosSlices::VISIONOS).targets.map(&:name)
  end

  # Android's ruby has no slices for the map to choose from.
  def test_an_android_ruby_holds_every_target
    android = RubyBuilder::Mobile::PLATFORMS.fetch("android")

    assert_same android, android.held(map: { "platforms" => { "android" => { "os" => "android" } } })
  end

  # A misspelled slice would otherwise build nothing, and say nothing, and
  # a device's slice without the Simulator's would ship unchecked.
  def test_a_map_that_lists_an_unknown_slice_or_half_of_a_systems_is_refused
    [["xros-arm46", "xros-arm64-simulator"], ["xros-arm64"], ["watchos-arm64"]].each do |slices|
      error = assert_raises(RuntimeError) { IosSlices.ruby(*IosSlices::IOS, *slices) }

      assert_equal "inputs/licenses.yml's prefixes for ios are #{[*IosSlices::IOS, *slices].map { |slice| "OutfittedRuby.xcframework/#{slice}/" }.join(', ')}, " \
        "where an ios ruby holds both slices of a system or neither, of these: OutfittedRuby.xcframework/ios-arm64/, " \
        "OutfittedRuby.xcframework/ios-arm64-simulator/, OutfittedRuby.xcframework/xros-arm64/, OutfittedRuby.xcframework/xros-arm64-simulator/", error.message
    end
  end

  # iOS's CRuby reports arm64-darwin, as macOS's does, so a target named
  # after RUBY_PLATFORM would let Bundler pick a macOS gem that can never
  # load on a phone. RubyGems knows no iOS, and reads "ios" as an unknown
  # system, which no published gem names; Android's names are Ruby's own
  # RUBY_PLATFORM there, which RubyGems reads as Linux with Android's C
  # library, which no glibc or musl gem fits.
  def test_no_desktop_gem_fits_a_mobile_target
    desktop = %w[
      arm64-darwin
      arm64-darwin-23
      universal-darwin
      aarch64-linux
      aarch64-linux-gnu
      aarch64-linux-musl
      x86_64-linux
      x86_64-linux-musl
    ]
    RubyBuilder::Mobile::PLATFORMS.values.flat_map(&:targets).map(&:name).each do |target|
      desktop.each { |name| refute Gem::Platform.new(name) === Gem::Platform.new(target), "#{name} fits #{target}" }
    end
    assert_equal %w[arm64 darwin], mobile("ios").targets.map(&:ruby_platform).uniq.first.split("-")
    assert_equal %w[aarch64 linux android], Gem::Platform.new("aarch64-linux-android").to_a
  end

  def test_each_target_names_the_toolchain_it_builds_with
    device, simulator, vision, vision_simulator = RubyBuilder::Mobile::PLATFORMS.fetch("ios").targets
    assert_equal ["iphoneos", "arm64-apple-ios15.0", "ios64-xcrun", "ios-arm64"], [device.sdk, device.triple, device.openssl, device.slice]
    assert_equal ["iphonesimulator", "arm64-apple-ios15.0-simulator", "iossimulator-arm64-xcrun", "ios-arm64-simulator"],
      [simulator.sdk, simulator.triple, simulator.openssl, simulator.slice]
    assert_equal ["xros", "arm64-apple-xros1.0", "ios64-xcrun", "xros-arm64"], [vision.sdk, vision.triple, vision.openssl, vision.slice]
    assert_equal ["xrsimulator", "arm64-apple-xros1.0-simulator", "iossimulator-arm64-xcrun", "xros-arm64-simulator"],
      [vision_simulator.sdk, vision_simulator.triple, vision_simulator.openssl, vision_simulator.slice]
    arm, intel = mobile("android").targets
    assert_equal %w[arm64-v8a aarch64-linux-android android-arm64], [arm.abi, arm.triple, arm.openssl]
    assert_equal %w[x86_64 x86_64-linux-android android-x86_64], [intel.abi, intel.triple, intel.openssl]
  end

  # Each mobile ruby builds on the system that has its tools: iOS on a
  # Mac, with Xcode, and Android on Linux, or a Mac, with the NDK.
  def test_each_mobile_runtime_builds_where_its_tools_run
    assert_equal %w[arm64-darwin], mobile("ios").hosts
    assert_equal %w[x86_64-linux arm64-darwin], mobile("android").hosts
    error = assert_raises(RuntimeError) { RubyBuilder.new(platform: mobile("ios"), host: Outfit::Platform.find("x86_64-linux")).call }
    assert_equal "ios rubies build on arm64-darwin only; this is x86_64-linux", error.message
  end

  def test_every_mobile_input_is_pinned_by_sha256
    pins = RubyBuilder.new(platform: mobile("ios")).sources.fetch("mobile")

    %w[openssl libyaml libffi ca-certificates].each do |name|
      assert_match(%r{\Ahttps://}, pins.fetch(name).fetch("url"), name)
      assert_match(/\A\h{64}\z/, pins.fetch(name).fetch("sha256"), name)
    end
    assert_equal %w[arm64-darwin x86_64-linux], pins.fetch("ndk").fetch("hosts").keys.sort
  end

  # Records each command and answers a download with its file name, for
  # a phone's recipe that builds a pinned source; tar unpacks OpenSSL's
  # tarball as the files of +lines+, by path.
  class PinnedPhone
    attr_reader :ran, :sources, :platform

    def initialize(platform, lines)
      @platform = RubyBuilder.platform(platform)
      @sources = YAML.safe_load_file(File.join(RubyBuilder::ROOT, "inputs", "sources.yml"))
      @lines = lines
      @ran = []
    end

    def fetch(url, _sha256) = File.basename(url)

    def run(*command, **)
      @ran << command
      return unless command.first == "tar"

      @lines.each do |path, text|
        file = File.join(command[command.index("-C") + 1], path)
        FileUtils.mkdir_p(File.dirname(file))
        File.write(file, text)
      end
    end
  end

  # Each phone's OpenSSL is built from its source with the platform's
  # series of Outfit's patches to OpenSSL's source, and a source the
  # series doesn't apply to stops the build before OpenSSL's Configure,
  # naming the patch.
  def test_a_phones_openssl_takes_its_series_of_outfits_patches
    version = RubyBuilder.new(platform: mobile("android")).sources.dig("mobile", "openssl", "version")
    series = Series.load(File.join(RubyBuilder::Patches::OPENSSL, version[/\A\d+\.\d+/]), "android")
    file = File.join("crypto", "x509", "x509_def.c")
    context = series.patches.flat_map { |patch| File.readlines(patch).grep(/\A[ -]/).reject { |line| line.start_with?("--- ") } }.join.gsub(/^./, "")

    built = openssl_built("android", file => context)
    assert_includes File.read(File.join(built.source, file)), %(        "/etc/ssl/certs/ca-certificates.crt",\n)
    assert(built.builder.ran.any? { |command| command.include?("./Configure") })

    error = assert_raises(RuntimeError) { openssl_built("android", file => "const char *X509_get_default_cert_file(void)\n") }
    assert_match(/\AOutfit's patches for android do not apply to OpenSSL #{Regexp.escape(version)}: system-default-cert-paths\.patch does not apply/,
      error.message)
  end

  Built = Data.define(:source, :builder)

  # Builds the first target's OpenSSL for the phone +name+ from a source
  # of the files +lines+ holds, with no NDK, in a folder that lasts while
  # the test runs, and returns OpenSSL's source and the commands run.
  private def openssl_built(name, lines)
    dir = Dir.mktmpdir
    @folders = [*@folders, dir]
    builder = PinnedPhone.new(name, lines)
    recipe = RubyBuilder::Android.new(builder:, build_dir: dir)
    recipe.define_singleton_method(:openssl_environment) { |_target| {} }
    target = RubyBuilder::Mobile::PLATFORMS.fetch(name).targets.first
    recipe.__send__(:build_openssl, target)
    Built.new(source: File.join(dir, "sources", "#{target.name}-openssl"), builder:)
  end

  def teardown
    FileUtils.rm_rf(@folders) if @folders
  end

  # A mobile ruby ships no LGPL library, so its release carries the
  # ruby, its SBOM, and its NOTICES.
  def test_a_release_publishes_each_mobile_runtime_with_its_sbom_and_notices
    assets = RubyBuilder.release_assets

    refute(assets.any? { |name| name.include?("visionos") })
    %w[ios android].each do |name|
      ruby = "ruby-#{RubyBuilder.new(platform: mobile(name)).ruby_version}.#{name}"
      assert_includes assets, "#{ruby}.tar.gz"
      assert_includes assets, "#{ruby}.spdx.json"
      assert_includes assets, "#{ruby}.notices.txt"
      refute_includes assets, "#{ruby}.sources.tar.gz"
    end
    ios = { archive: "ruby-1.2.3.ios.tar.gz", sbom: "ruby-1.2.3.ios.spdx.json", notices: "ruby-1.2.3.ios.notices.txt" }
    assert_equal ios, RubyBuilder.new(platform: mobile("ios")).assets(version: "1.2.3")
  end

  # Android's seccomp filter for apps stops a process that calls setgid,
  # setuid, setregid, setreuid, setresgid, or setgroups, and lets it call
  # setresuid (bionic, libc/SECCOMP_BLOCKLIST_APP.TXT, at 731631f);
  # bionic's setegid calls setresgid, and its initgroups setgroups.
  # configure finds each, as on Linux, and process.c calls its own in
  # their place, which answer as Linux answers a process without
  # CAP_SETGID or CAP_SETUID: Process.egid= with the current group ID
  # succeeds and with another raises EPERM, where the app would end or
  # NotImplementedError rise.
  # The Android ruby keeps the wrappers RubyGems wrote for its gems'
  # commands in bin/, as a desktop ruby does, where RubyContents#binaries
  # finds them, and leaves out the ruby program
  # make install put beside them: the ruby's is librubyexe.so,
  # and an app links bin/ruby to it as it starts.
  def test_android_keeps_its_gems_commands_but_not_make_installs_ruby
    Dir.mktmpdir do |dir|
      roots = %w[aarch64 x86_64].to_h do |arch|
        root = File.join(dir, arch)
        FileUtils.mkdir_p([File.join(root, "bin"), File.join(root, "lib", "ruby", "4.1.0+5", "#{arch}-linux-android"), File.join(root, "include")])
        File.write(File.join(root, "bin", "ruby"), "ELF #{arch}")
        File.write(File.join(root, "bin", "rake"), "#!/bin/sh\n# rake's wrapper\n")
        File.write(File.join(root, "lib", "ruby", "4.1.0+5", "#{arch}-linux-android", "rbconfig.rb"), arch)
        [arch, root]
      end
      builder = RubyBuilder::Android.allocate
      builder.instance_variable_set(:@roots, roots)
      stage = File.join(dir, "stage")

      builder.__send__(:merge_trees, stage)

      assert_equal ["rake"], Dir.children(File.join(stage, "bin"))
      assert_equal "#!/bin/sh\n# rake's wrapper\n", File.read(File.join(stage, "bin", "rake"))
      assert_path_exists File.join(stage, "lib", "ruby", "4.1.0+5", "x86_64-linux-android", "rbconfig.rb")
    end
  end

  # Android's seccomp filter stops the ID calls configure finds in bionic,
  # and Ruby is built with them, answered by a patch, not told they are
  # missing.
  def test_android_ruby_is_built_with_the_id_calls_the_seccomp_filter_stops
    assert_empty RubyBuilder::Android::CONFIGURE.grep(/\Aac_cv_func_/)
  end

  # Every platform's ruby takes Outfit's patches, so each platform has a
  # series in the line of the Ruby it pins, and each patch it names is
  # there.
  def test_each_platforms_series_is_in_the_line_of_its_ruby
    sources = YAML.safe_load_file(File.join(RubyBuilder::ROOT, "inputs", "sources.yml"))
    version = sources.dig("ruby", "version")
    [*Outfit::Platform::NAMES, "ios", "visionos", "android"].each do |platform|
      line = File.join(RubyBuilder::Patches::FOLDER, version[/\A\d+\.\d+/])
      patches = Series.load(line, platform).patches

      refute_empty patches, platform
      patches.each { |patch| assert_path_exists patch }
    end
  end

  # Android lets an app write code and run it, so its Ruby has YJIT and
  # ZJIT, as a desktop's does, compiled by rustc for each target and
  # taken into libruby by the NDK's linker and objcopy, not the build
  # machine's. iOS gives an app no such memory, so its Ruby has no JIT.
  def test_android_ruby_has_yjit_and_zjit_as_a_desktops_does_and_ios_ruby_none
    arm, intel = mobile("android").targets

    assert_equal [
      "--enable-yjit",
      "--enable-zjit",
      "rustc_flags=--target=aarch64-linux-android",
      "LD=/ndk/bin/ld.lld",
      "OBJCOPY=/ndk/bin/llvm-objcopy",
], RubyBuilder::Android.jit_options(arm, "/ndk/bin")
    assert_includes RubyBuilder::Android.jit_options(intel, "/ndk/bin"), "rustc_flags=--target=x86_64-linux-android"
    assert_equal %w[--disable-yjit --disable-zjit], RubyBuilder::Mobile::NO_JIT
    refute RubyBuilder::IOS.method_defined?(:jit_options, false) || RubyBuilder::IOS.private_method_defined?(:jit_options, false)
  end

  # The builtin binary the build machine's miniruby writes holds the
  # builtins it loaded, and a Ruby without YJIT never loads yjit.rb,
  # which a Ruby with YJIT then cannot find at boot ("[BUG]
  # builtin_lookup: can not find yjit"), so that miniruby is built with
  # the target's JITs, and the build stops where configure chose others.
  def test_the_build_machines_miniruby_has_the_targets_jits
    assert_equal RubyBuilder::Android::JITS, RubyBuilder::Android.allocate.__send__(:jits)
    assert_equal RubyBuilder::Android::JITS, RubyBuilder::Android.jit_options(mobile("android").targets.first, "/ndk/bin").first(2)
    assert_equal RubyBuilder::Mobile::NO_JIT, RubyBuilder::IOS.allocate.__send__(:jits)
    Dir.mktmpdir do |dir|
      makefile = File.join(dir, "Makefile")
      File.write(makefile, "RUSTC = rustc\nYJIT_SUPPORT=yes\nYJIT_LIBS=target/release/libyjit.a\nZJIT_SUPPORT=no\n")

      assert_equal({ "YJIT_SUPPORT" => "yes", "ZJIT_SUPPORT" => "no" }, RubyBuilder::Mobile.jits_built(makefile))
      File.write(makefile, "YJIT_SUPPORT=no\n")
      assert_raises(RuntimeError) { RubyBuilder::Mobile.jits_built(makefile) }
    end
  end

  # A phone's ruby keeps the bundled gems its own Ruby's source
  # bundles, as a musl ruby does, which a later snapshot of Ruby's
  # master may add to, and not inputs/sources.yml's list of the
  # bundled gems of a preview.
  def test_a_phone_runtime_keeps_the_bundled_gems_of_the_source_it_built
    Dir.mktmpdir do |source|
      FileUtils.mkdir_p(File.join(source, "gems"))
      File.write(File.join(source, "gems", "bundled_gems"), "# gem-name version-to-bundle repository-url\n" \
        "minitest 6.1.0 https://example.test/minitest\nnewer 1.0.0 https://example.test/newer\n\n")
      ios = RubyBuilder::IOS.allocate.tap { |ruby| ruby.instance_variable_set(:@source, source) }

      assert_equal %w[minitest newer], ios.__send__(:bundled_gems)
    end
  end

  # iOS's Ruby is a dynamic library, as Android's is, and links each
  # extension as one too (-dynamiclib, not the -bundle iOS takes in no
  # framework), with room in its header for the install name its
  # framework gets; Ruby loads each with dlopen.
  def test_ios_ruby_is_shared_and_its_extensions_are_dynamic_libraries_it_loads
    ios = RubyBuilder::IOS.allocate
    options = ios.__send__(:target_options, nil, { libffi: "/ffi" })

    assert_includes options, "LDSHARED=$(CC) -dynamiclib -Wl,-headerpad_max_install_names"
    refute_includes options, "--disable-dln"
  end

  # A shared Ruby's install puts its library at libdir/LIBRUBY_SO, which
  # RbConfig names and ruby/spec looks for, as Android's line names its
  # libruby.so there; on iOS the library is OutfittedRuby.framework,
  # so the line names that framework. An install that put no library
  # there is refused, not listed.
  def test_ios_lists_rubys_library_where_rubys_install_put_it
    Dir.mktmpdir do |root|
      ios = RubyBuilder::IOS.allocate
      error = assert_raises(RuntimeError) { ios.__send__(:library_line, root) }
      assert_equal "#{root} has no lib/libruby.dylib, which a shared Ruby's install puts at libdir/LIBRUBY_SO", error.message

      FileUtils.mkdir_p(File.join(root, "lib"))
      File.write(File.join(root, "lib", "libruby.dylib"), "")

      assert_equal "OutfittedRuby\tlib/libruby.dylib\n", ios.__send__(:library_line, root)
    end
  end

  # Ruby's dln.c finds an extension's Init function with dlsym, so the
  # function must be exported, as a desktop's extensions export theirs.
  # configure hides libruby's own names itself, through XCFLAGS, which
  # extensions do not take; a -fvisibility=hidden in CFLAGS would hide
  # every extension's Init function too.
  def test_ios_extensions_keep_their_init_functions_visible
    options = RubyBuilder::IOS.allocate.__send__(:target_options, nil, { libffi: "/ffi" })

    assert_includes options, "CFLAGS=-Os"
    assert_empty options.grep(/visibility/)
  end

  # Each extension's framework is named for the feature Ruby requires
  # it by, as CPython names each module's framework for its dotted name,
  # wherever under lib/ruby the extension is installed: a bundled gem's
  # is installed twice, and both copies are one framework.
  def test_each_ios_extensions_framework_is_named_for_its_feature
    assert_equal "outfittedrubyext.json.ext.parser.bundle", RubyBuilder::IOS.extension_name("4.1.0/arm64-darwin/json/ext/parser.bundle")
    assert_equal ["outfittedrubyext.racc.cparse.bundle"] * 2,
      ["gems/4.1.0/gems/racc-1.8.1/lib/racc/cparse.bundle", "gems/4.1.0/extensions/arm64-darwin/4.1.0/racc-1.8.1/racc/cparse.bundle"]
        .map { |path| RubyBuilder::IOS.extension_name(path) }
    assert_equal "outfittedrubyext.io.nonblock.bundle", RubyBuilder::IOS.extension_name("4.1.0/arm64-darwin/io/nonblock.bundle")
    error = assert_raises(RuntimeError) { RubyBuilder::IOS.extension_name("site_ruby/thing.bundle") }
    assert_equal "lib/ruby/site_ruby/thing.bundle is in no folder Ruby requires an extension from", error.message
  end

  # configure is told iOS lacks only what its SDK or an app's process
  # forbids, or lacks; backtrace is in the SDK, so a [BUG] report lists
  # the C frames.
  def test_ios_ruby_keeps_backtrace_for_its_crash_reports
    assert_equal %w[fork system syscall __syscall getentropy dup3 pipe2], RubyBuilder::IOS::MISSING
  end

  def test_platform_finds_desktop_and_mobile_runtimes_by_name
    assert_equal Outfit::Platform.find("x86_64-linux"), RubyBuilder.platform("x86_64-linux")
    assert_equal "android", RubyBuilder.platform("android").name
    assert_raises(Outfit::UsageError) { RubyBuilder.platform("arm64-ios") }
  end
end
