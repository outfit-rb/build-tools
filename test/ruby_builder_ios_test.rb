# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/command_recorder"
require_relative "../tasks/ruby_builder"

# What iOS's recipe asks of Xcode's tools and leaves in each slice of the
# XCFramework, with a recorder in place of Xcode: the compiler for each
# SDK, the framework and its Info.plist, and the check of each extension.
class RubyBuilderIosTest < Minitest::Test
  MACHO = [0xfeedfacf, 0x0100000c, 0, 6].pack("V4")

  def setup
    @dir = Dir.mktmpdir("ios")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # iOS's two, and visionOS's two.
  def targets
    RubyBuilder::Mobile::PLATFORMS.fetch("ios").targets
  end

  def answers
    {
      %w[xcrun --sdk iphoneos --show-sdk-path] => "/sdk/iphoneos\n",
      %w[xcrun --sdk iphonesimulator --show-sdk-path] => "/sdk/iphonesimulator\n",
      %w[xcrun --sdk iphoneos --find clang] => "/bin/clang\n",
      %w[xcrun --sdk iphoneos --find clang++] => "/bin/clang++\n",
      %w[xcrun --sdk iphonesimulator --find clang] => "/bin/clang\n",
      %w[xcrun --sdk xros --show-sdk-path] => "/sdk/xros\n",
      %w[xcrun --sdk xrsimulator --show-sdk-path] => "/sdk/xrsimulator\n",
      %w[xcrun --sdk xros --find clang] => "/bin/clang\n",
      %w[xcrun --sdk xros --find clang++] => "/bin/clang++\n",
      %w[xcrun --sdk xrsimulator --find clang] => "/bin/clang\n",
    }
  end

  def ios(extra = {}, opt_in: false, &)
    recorder = CommandRecorder.new("ios", answers: answers.merge(extra), opt_in:, &)
    [RubyBuilder::IOS.new(builder: recorder, build_dir: File.join(@dir, "build")), recorder]
  end

  def test_the_compiler_is_xcodes_for_the_targets_sdk_and_triple_and_its_sdk_is_asked_once
    recipe, recorder = ios
    device, simulator = targets

    assert_equal "/bin/clang -target arm64-apple-ios15.0 -isysroot /sdk/iphoneos", recipe.__send__(:compiler, device)
    assert_equal "/bin/clang++ -target arm64-apple-ios15.0 -isysroot /sdk/iphoneos", recipe.__send__(:compiler, device, "clang++")
    assert_equal "/bin/clang -target arm64-apple-ios15.0-simulator -isysroot /sdk/iphonesimulator", recipe.__send__(:compiler, simulator)
    assert_equal 1, recorder.captured.count(%w[xcrun --sdk iphoneos --show-sdk-path])
  end

  # pty starts a program on a pseudo-terminal with fork, which an app on an
  # iPhone gets EPERM from, so Ruby's pty.c fails to link in a ruby built
  # without it.
  def test_the_pty_extension_is_left_out_because_it_needs_the_fork_ios_lacks
    recipe, = ios

    assert_equal %w[win32 win32ole -test-/* pty], recipe.__send__(:without_extensions)
  end

  # Ruby installs expect.rb, which needs no fork, only with the pty
  # extension.
  def test_each_targets_ruby_has_expect_though_it_is_built_without_pty
    recipe, = ios
    stub_compiling(recipe, library: "4.0.0+1")

    root = recipe.__send__(:build_target, targets.first)

    assert_equal "class IO; end\n", File.read(File.join(root, "lib", "ruby", "4.0.0+1", "expect.rb"))
  end

  # Stands in for the compiler: a source with expect.rb in the build
  # folder, and an install of a Ruby whose library is in lib/ruby/+library+.
  def stub_compiling(recipe, library:)
    recipe.define_singleton_method(:build_dependencies) { |_| {} }
    recipe.define_singleton_method(:configure_options) { |*| [] }
    recipe.define_singleton_method(:environment) { |_| {} }
    recipe.define_singleton_method(:use_host_builtin_binary) { |_| nil }
    recipe.define_singleton_method(:archives) { |_| [] }
    recipe.define_singleton_method(:prepare_source) do |source|
      FileUtils.mkdir_p(File.join(source, "ext", "pty", "lib"))
      File.write(File.join(source, "ext", "pty", "lib", "expect.rb"), "class IO; end\n")
      File.write(File.join(source, "rbconfig.rb"), %(  CONFIG["ruby_version"] = "#{library}"\n  CONFIG["ENABLE_SHARED"] = "yes"\n))
    end
    recipe.define_singleton_method(:logged) do |_name, *command, **|
      installed = command.grep(/\ADESTDIR=/).first
      FileUtils.mkdir_p(File.join(installed.delete_prefix("DESTDIR="), "lib", "ruby", library)) if installed
    end
  end

  def test_ruby_is_built_for_the_hosts_darwin_triple_with_the_compilers_and_the_ios_floor_in_its_environment
    recipe, = ios
    device = targets.first

    assert_equal "aarch64-apple-darwin", recipe.__send__(:host_triple, device)
    assert_equal({
"CC" => "/bin/clang -target arm64-apple-ios15.0 -isysroot /sdk/iphoneos",
"CXX" => "/bin/clang++ -target arm64-apple-ios15.0 -isysroot /sdk/iphoneos",
"IPHONEOS_DEPLOYMENT_TARGET" => "15.0",
}, recipe.__send__(:environment, device))
  end

  def test_openssl_is_built_for_the_ios_floor_with_the_simulators_own_flag_for_the_simulator
    recipe, = ios
    device, simulator = targets

    assert_equal({ "IPHONEOS_DEPLOYMENT_TARGET" => "15.0" }, recipe.__send__(:openssl_environment, device))
    assert_equal ["-mios-version-min=15.0"], recipe.__send__(:openssl_options, device)
    assert_equal ["-mios-simulator-version-min=15.0"], recipe.__send__(:openssl_options, simulator)
  end

  def test_visionos_ruby_is_built_with_its_compiler_and_its_floor
    recipe, = ios
    vision = targets[2]

    assert_equal "aarch64-apple-darwin", recipe.__send__(:host_triple, vision)
    assert_equal({
      "CC" => "/bin/clang -target arm64-apple-xros1.0 -isysroot /sdk/xros",
      "CXX" => "/bin/clang++ -target arm64-apple-xros1.0 -isysroot /sdk/xros",
      "XROS_DEPLOYMENT_TARGET" => "1.0",
    }, recipe.__send__(:environment, vision))
  end

  # OpenSSL has no target for visionOS, and its targets for iOS ask xcrun
  # for iOS's compiler unless they are given one.
  def test_visionos_openssl_is_built_with_visionos_compiler_and_none_of_ios_flags
    recipe, = ios
    vision, simulator = targets.last(2)

    assert_equal({ "XROS_DEPLOYMENT_TARGET" => "1.0", "CC" => "/bin/clang -target arm64-apple-xros1.0 -isysroot /sdk/xros" }, recipe.__send__(:openssl_environment, vision))
    assert_equal "/bin/clang -target arm64-apple-xros1.0-simulator -isysroot /sdk/xrsimulator", recipe.__send__(:openssl_environment, simulator).fetch("CC")
    assert_empty recipe.__send__(:openssl_options, vision) + recipe.__send__(:openssl_options, simulator)
  end

  def test_a_visionos_slices_frameworks_name_its_platform_and_its_floor
    device, simulator = targets.last(2).map { |target| RubyBuilder::IOS.info("OutfittedRuby", version: "4.0.0", target:) }

    assert_equal [["XROS"], "1.0"], device.values_at("CFBundleSupportedPlatforms", "MinimumOSVersion")
    assert_equal ["XRSimulator"], simulator.fetch("CFBundleSupportedPlatforms")
  end

  def test_the_sdks_stub_vnode_header_is_written_before_ruby_is_compiled
    recipe, recorder = ios
    recipe.define_singleton_method(:prepare_source) { |source| source }
    recipe.define_singleton_method(:build_host_miniruby) { "host" }
    recipe.define_singleton_method(:build_target, &:name)

    roots = recipe.__send__(:compile_rubies)

    assert_equal recorder.platform.targets.to_h { |target| [target, target.name] }, roots
    assert_equal RubyBuilder::IOS::VNODE, File.read(File.join(@dir, "build", "stub", "sys", "vnode.h"))
  end

  def test_the_frameworks_version_is_the_numbers_of_rubys_version
    recipe, recorder = ios

    assert_equal recorder.sources.fetch("ruby").fetch("version")[/\A\d+\.\d+\.\d+/], recipe.__send__(:bundle_version)
  end

  def test_the_frameworks_headers_are_rubys_with_its_configuration_header_beside_the_rest
    recipe, = ios
    root = File.join(@dir, "root")
    include = File.join(root, "include", "ruby-4.0.0")
    FileUtils.mkdir_p([File.join(root, "lib", "ruby", "4.0.0"), File.join(include, "arm64-darwin", "ruby"), File.join(include, "ruby")])
    File.write(File.join(include, "ruby.h"), "ruby")
    File.write(File.join(include, "arm64-darwin", "ruby", "config.h"), "config")
    framework = File.join(@dir, "OutfittedRuby.framework")
    FileUtils.mkdir_p(framework)

    headers = recipe.__send__(:headers, root, framework)

    assert_equal File.join(framework, "Headers"), headers
    assert_equal %w[ruby ruby.h], Dir.children(headers).sort
    assert_equal "config", File.read(File.join(headers, "ruby", "config.h"))
  end

  # The framework is Ruby's static libruby, loaded whole, under the install
  # name an app finds it by, with the symbols Ruby's Darwin build hides,
  # stripped, with the headers and the Info.plist of its slice.
  def test_a_slice_s_framework_links_the_static_libruby_whole_and_is_stripped_and_given_its_plist
    plist = nil
    recipe, recorder = ios { |command| plist = JSON.parse(File.read(command.last)) if command.first == "plutil" }
    device = targets.first
    root = File.join(@dir, "root")
    include = File.join(root, "include", "ruby-4.0.0")
    FileUtils.mkdir_p([File.join(root, "lib", "ruby", "4.0.0"), File.join(include, "arm64-darwin", "ruby")])
    File.write(File.join(include, "arm64-darwin", "ruby", "config.h"), "config")
    recipe.instance_variable_set(:@archives, { device => ["/build/libruby-static.a"] })
    framework = recipe.__send__(:framework, device, root)

    folder = File.join(@dir, "build", "arm64-ios", "package", "OutfittedRuby.framework")
    assert_equal folder, framework
    link = recorder.ran.find { |command| command.include?("-dynamiclib") }
    assert_equal %w[/bin/clang -target arm64-apple-ios15.0 -isysroot /sdk/iphoneos -dynamiclib -install_name], link.first(7)
    assert_includes link.join(" "), "-Wl,-unexported_symbol,_Init_*"
    assert_includes link, "-Wl,-force_load,/build/libruby-static.a"
    assert_equal ["-o", File.join(folder, "OutfittedRuby")], link.last(2)
    assert recorder.ran?("xcrun", "strip", "-x", File.join(folder, "OutfittedRuby"))
    assert_equal ["plutil", "-convert", "xml1", "-o", File.join(folder, "Info.plist")], recorder.ran.find { |command| command.first == "plutil" }.first(5)
    assert_equal ["iPhoneOS", "OutfittedRuby", "15.0"], [plist.fetch("CFBundleSupportedPlatforms").first, plist.fetch("CFBundleExecutable"), plist.fetch("MinimumOSVersion")]
    assert_path_exists File.join(folder, "Headers", "ruby", "config.h")
  end

  GMP = "@rpath/OutfittedRubyGMP.framework/OutfittedRubyGMP"

  # Links the framework of an opt-in ruby whose library needs +needed+ and
  # imports +imported+, and returns the commands it ran.
  def link_opt_in(needed: GMP, imported: "(undefined) external ___gmpz_mul (from OutfittedRubyGMP)\n")
    otool = "file:\n\t@rpath/OutfittedRuby.framework/OutfittedRuby (compatibility version 0.0.0)\n\t#{needed} (compatibility version 16.0.0)\n"
    recipe, recorder = ios({ %w[xcrun otool -L] => otool, %w[xcrun nm -m -u] => imported }, opt_in: true)
    %i[headers info].each { |step| recipe.define_singleton_method(step) { |*| nil } }
    recipe.instance_variable_set(:@archives, { targets.first => ["/build/libruby-static.a"] })
    recipe.__send__(:framework, targets.first, File.join(@dir, "root"))
    recorder.ran
  end

  # iOS loads GMP from the framework an app's build makes of it, which
  # Ruby's looks for beside itself as well as along the app's run paths.
  def test_an_opt_in_rubys_framework_links_gmp_and_looks_for_its_framework_beside_itself
    link = link_opt_in.find { |command| command.include?("-dynamiclib") }

    gmp = File.join(@dir, "build", "rubies", "arm64-ios", "gmp-prefix", "lib")
    assert_equal ["-L#{gmp}", "-lgmp", "-Wl,-rpath,@loader_path/.."], link[link.index("-lgmp") - 1, 3]
  end

  def test_an_opt_in_ruby_whose_library_uses_no_gmp_is_refused
    binary = File.join(@dir, "build", "arm64-ios", "package", "OutfittedRuby.framework", "OutfittedRuby")

    [{ needed: "/usr/lib/libz.1.dylib" }, { imported: "(undefined) external _puts (from libSystem)\n" }].each do |without|
      error = assert_raises(RuntimeError) { link_opt_in(**without) }
      assert_equal "#{binary} imports nothing from #{GMP}, so its Ruby doesn't use GMP", error.message
    end
  end

  # Packs one slice, whose framework and extensions are stood in for, and
  # returns its folder.
  def pack_slice(opt_in:)
    answers = {
      %w[xcrun otool -L] => "file:\n\t#{GMP} (compatibility version 16.0.0)\n",
      %w[xcrun nm -m -u] => "",
      %w[xcrun otool -D] => "/build/libruby.dylib:\n@rpath/old/OutfittedRuby\n",
    }
    recipe, = ios(answers, opt_in:)
    root = File.join(@dir, "root")
    slice = File.join(@dir, "stage", "OutfittedRuby.xcframework", "ios-arm64")
    gmp = File.join(@dir, "build", "rubies", "arm64-ios", "gmp-prefix", "lib")
    FileUtils.mkdir_p([File.join(root, "lib", "ruby"), File.join(root, "include"), slice, gmp])
    File.write(File.join(root, "lib", "libruby.dylib"), "")
    File.binwrite(File.join(gmp, "libgmp.10.dylib"), MACHO)
    recipe.instance_variable_set(:@roots, { targets.first => root })
    recipe.define_singleton_method(:framework) { |_target, _root| "framework" }
    %i[copy_certificates check_embedder].each { |step| recipe.define_singleton_method(step) { |*| nil } }
    recipe.__send__(:package, File.join(@dir, "stage"))
    slice
  end

  # The slice's list gives GMP a framework's name and its path, as it
  # gives each extension, so what makes an app of the list makes GMP's
  # framework too.
  def test_an_opt_in_rubys_slice_holds_gmp_and_lists_it_as_a_framework
    slice = pack_slice(opt_in: true)

    assert_equal MACHO, File.binread(File.join(slice, "lib", "libgmp.dylib"))
    assert_equal "OutfittedRuby\tlib/libruby.dylib\nOutfittedRubyGMP\tlib/libgmp.dylib\n", File.read(File.join(slice, "outfit.links"))
  end

  def test_a_default_rubys_slice_holds_no_gmp
    slice = pack_slice(opt_in: false)

    assert_equal ["ruby"], Dir.children(File.join(slice, "lib"))
    assert_equal "OutfittedRuby\tlib/libruby.dylib\n", File.read(File.join(slice, "outfit.links"))
  end

  # What `otool -L`, `nm -m -u`, `nm -g -U -j`, and `nm -j` print of a
  # dynamic library that a build of iOS's Ruby made well.
  GOOD = {
    %w[xcrun otool -L] => "file:\n\t@rpath/OutfittedRuby.framework/digest.bundle (compatibility version 0.0.0)\n\t/System/Library/Frameworks/Security.framework/Security (compatibility version 1.0.0)\n" \
      "\t@rpath/OutfittedRuby.framework/OutfittedRuby (compatibility version 0.0.0)\n\t/usr/lib/libSystem.B.dylib (compatibility version 1.0.0)\n",
    %w[xcrun nm -m -u] => "                 (undefined) external _puts (from libSystem)\n",
    %w[xcrun nm -g -U -j] => "_Init_digest\n",
    %w[xcrun nm -j] => "_Init_digest\n_puts\n",
  }.freeze

  def extension(name = "digest.bundle", bytes: MACHO)
    file = File.join(@dir, name)
    File.binwrite(file, bytes)
    file
  end

  def check(file, answers = GOOD)
    recipe, = ios(answers)
    recipe.__send__(:check_extension, file)
  end

  def test_an_extension_that_is_a_dynamic_library_of_apples_and_rubys_libraries_that_exports_its_init_function_passes
    assert_nil check(extension)
  end

  def test_a_file_that_is_not_a_64_bit_dynamic_library_is_refused
    file = extension(bytes: [0xfeedfacf, 0x0100000c, 0, 8].pack("V4"))

    assert_equal "#{file} is not a 64-bit Mach-O dynamic library", assert_raises(RuntimeError) { check(file) }.message
  end

  def test_an_extension_that_needs_a_library_ios_does_not_provide_is_refused
    file = extension

    error = assert_raises(RuntimeError) { check(file, GOOD.merge(%w[xcrun otool -L] => "file:\n\t@rpath/digest (compatibility version 0.0.0)\n\t/opt/homebrew/lib/libz.dylib (compatibility version 1.0.0)\n")) }

    assert_equal "#{file} needs libraries iOS does not provide: /opt/homebrew/lib/libz.dylib", error.message
  end

  def test_an_extension_that_looks_a_symbol_up_in_no_named_library_is_refused
    file = extension
    lookup = "                 (undefined) external _x (dynamically looked up)\n"

    error = assert_raises(RuntimeError) { check(file, GOOD.merge(%w[xcrun nm -m -u] => lookup)) }

    assert_equal "#{file} looks up symbols in no named library: #{lookup}", error.message
  end

  def test_an_extension_that_does_not_export_the_function_ruby_looks_it_up_by_is_refused
    file = extension

    error = assert_raises(RuntimeError) { check(file, GOOD.merge(%w[xcrun nm -g -U -j] => "_Init_other\n")) }

    assert_equal "#{file} does not export Init_digest, which Ruby looks it up by", error.message
  end

  def slice_with(*bundles)
    slice = File.join(@dir, "slice")
    bundles.each do |name, bytes|
      file = File.join(slice, "lib", "ruby", name)
      FileUtils.mkdir_p(File.dirname(file))
      File.binwrite(file, bytes)
    end
    slice
  end

  # Each extension of a slice is pointed at the framework, checked,
  # stripped, and listed under its framework's name, beside the line for
  # Ruby's own library; a bundled gem's two copies are one name.
  def test_each_extension_of_a_slice_is_pointed_at_the_framework_checked_stripped_and_listed
    recipe, recorder = ios(GOOD.merge(%w[xcrun otool -D] => "/build/libruby.dylib:\n@rpath/old/OutfittedRuby\n"))
    slice = slice_with(["4.0.0/arm64-darwin/digest.bundle", MACHO], ["gems/4.0.0/gems/racc-1.8.1/lib/racc/cparse.bundle", "#{MACHO}a".b],
      ["gems/4.0.0/extensions/arm64-darwin/4.0.0/racc-1.8.1/racc/cparse.bundle", "#{MACHO}a".b])
    recipe.define_singleton_method(:check_extension) { |_file| nil }
    recipe.define_singleton_method(:manifest) { |_slice, _name, _file| nil }

    recipe.__send__(:list_extensions, targets.first, slice, "OutfittedRuby\tlib/libruby.dylib\n")

    assert_equal [
      "OutfittedRuby\tlib/libruby.dylib\n",
      "outfittedrubyext.digest.bundle\tlib/ruby/4.0.0/arm64-darwin/digest.bundle\n",
      "outfittedrubyext.racc.cparse.bundle\tlib/ruby/gems/4.0.0/extensions/arm64-darwin/4.0.0/racc-1.8.1/racc/cparse.bundle\n",
      "outfittedrubyext.racc.cparse.bundle\tlib/ruby/gems/4.0.0/gems/racc-1.8.1/lib/racc/cparse.bundle\n",
], File.readlines(File.join(slice, "outfit.links"))
    assert_equal 3, recorder.ran.count { |command| command.first(3) == ["xcrun", "install_name_tool", "-change"] }
    assert_equal 3, recorder.ran.count { |command| command.first(3) == ["xcrun", "strip", "-x"] }
  end

  def test_two_extensions_of_one_name_that_differ_are_refused
    recipe, = ios(GOOD.merge(%w[xcrun otool -D] => "/build/libruby.dylib:\n@rpath/old/OutfittedRuby\n"))
    slice = slice_with(["gems/4.0.0/gems/racc-1.8.1/lib/racc/cparse.bundle", "#{MACHO}a".b],
      ["gems/4.0.0/extensions/arm64-darwin/4.0.0/racc-1.8.1/racc/cparse.bundle", "#{MACHO}b".b])
    recipe.define_singleton_method(:check_extension) { |_file| nil }
    recipe.define_singleton_method(:manifest) { |_slice, _name, _file| nil }

    error = assert_raises(RuntimeError) { recipe.__send__(:list_extensions, targets.first, slice, "") }

    assert_match(%r{\Alib/ruby/gems/4.0.0/extensions/arm64-darwin/4.0.0/racc-1.8.1/racc/cparse.bundle and lib/ruby/gems/4.0.0/gems/racc-1.8.1/lib/racc/cparse.bundle would both be outfittedrubyext.racc.cparse.bundle\z}, error.message)
  end

  def test_a_link_among_the_extensions_is_left_out_of_the_list
    recipe, = ios({ %w[xcrun otool -D] => "/build/libruby.dylib:\n@rpath/old/OutfittedRuby\n" })
    slice = slice_with(["4.0.0/arm64-darwin/digest.bundle", MACHO])
    File.symlink("digest.bundle", File.join(slice, "lib", "ruby", "4.0.0", "arm64-darwin", "link.bundle"))
    recipe.define_singleton_method(:check_extension) { |_file| nil }
    recipe.define_singleton_method(:manifest) { |_slice, _name, _file| nil }

    recipe.__send__(:list_extensions, targets.first, slice, "")

    assert_equal ["outfittedrubyext.digest.bundle\tlib/ruby/4.0.0/arm64-darwin/digest.bundle\n"], File.readlines(File.join(slice, "outfit.links"))
  end

  # Apple asks a privacy manifest of the libraries an app links, so an
  # extension that links OpenSSL gets the manifest its source publishes,
  # and one that doesn't gets none.
  def test_an_extension_that_links_openssl_gets_the_privacy_manifest_openssls_source_publishes
    manifest = nil
    recipe, recorder = ios({ %w[xcrun nm -j] => "_OPENSSL_init_crypto\n_puts\n" }) do |command|
      next unless command.first == "tar"

      source = command[command.index("-C") + 1]
      FileUtils.mkdir_p(File.join(source, "os-dep", "Apple"))
      File.write(File.join(source, "os-dep", "Apple", "PrivacyInfo.xcprivacy"), "privacy")
    end
    slice = File.join(@dir, "slice")

    recipe.__send__(:manifest, slice, "outfittedrubyext.openssl.bundle", "openssl.bundle")

    assert_equal "privacy", File.read(File.join(slice, "privacy", "outfittedrubyext.openssl.bundle.xcprivacy"))
    assert_includes recorder.ran.find { |command| command.first == "tar" }, "*/os-dep/Apple/PrivacyInfo.xcprivacy"
    assert_nil manifest
  end

  def test_an_extension_that_links_no_library_apple_asks_a_manifest_of_gets_none
    recipe, recorder = ios({ %w[xcrun nm -j] => "_puts\n" })

    recipe.__send__(:manifest, File.join(@dir, "slice"), "outfittedrubyext.digest.bundle", "digest.bundle")

    assert_empty recorder.ran
    refute_path_exists File.join(@dir, "slice", "privacy")
  end

  # xcodebuild makes a slice for each framework it is given; one that
  # leaves a slice out leaves the packing nothing to put Ruby in.
  def test_an_xcframework_with_no_slice_for_a_target_is_refused
    recipe, = ios
    device = targets.first
    recipe.instance_variable_set(:@roots, { device => File.join(@dir, "root") })
    recipe.define_singleton_method(:framework) { |_target, _root| "framework" }
    stage = File.join(@dir, "stage")

    error = assert_raises(RuntimeError) { recipe.__send__(:package, stage) }

    assert_equal "#{File.join(stage, 'OutfittedRuby.xcframework')} has no slice ios-arm64", error.message
  end
end
