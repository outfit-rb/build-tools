# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/command_recorder"
require_relative "../tasks/ruby_builder"

# What Android's recipe asks of the NDK and leaves in the AAR, with a
# recorder in place of the NDK's tools: where the NDK is unpacked, which
# compiler each ABI gets, how each library is checked, and how the AAR
# is made.
class RubyBuilderAndroidTest < Minitest::Test
  ELF = "\x7FELF".b

  # What llvm-readelf prints of a library that needs only Android's own,
  # aligned to 16 KB, whose run path is its own folder.
  READELF = {
    "-dW" => " 0x0000000000000001 (NEEDED)             Shared library: [libc.so]\n" \
      " 0x000000000000001d (RUNPATH)            Library runpath: [$ORIGIN]\n",
    "-lW" => "  LOAD           0x000000 0x0000000000000000 0x0000000000000000 0x000100 0x000100 R   0x4000\n" \
      "  LOAD           0x004000 0x0000000000004000 0x0000000000004000 0x000100 0x000100 R E 0x4000\n",
  }.freeze

  def setup
    @dir = Dir.mktmpdir("android")
    @ndk = File.join(@dir, "ndk")
    @tools = File.join(@ndk, "toolchains", "llvm", "prebuilt", "linux-x86_64", "bin")
    FileUtils.mkdir_p(@tools)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def targets
    RubyBuilder.platform("android").targets
  end

  # What llvm-readelf answers for each flag, with +changes+, by flag, in
  # place of READELF's.
  def readelf(changes = {})
    READELF.merge(changes).transform_keys { |flag| [File.join(@tools, "llvm-readelf"), flag] }
  end

  def android(answers = readelf, host: "x86_64-linux", opt_in: false, &)
    recorder = CommandRecorder.new("android", answers:, host:, opt_in:, &)
    [RubyBuilder::Android.new(builder: recorder, build_dir: File.join(@dir, "build")), recorder]
  end

  # The recipe with its NDK already unpacked.
  def ready(answers = readelf, opt_in: false, &)
    recipe, recorder = android(answers, opt_in:, &)
    recipe.instance_variable_set(:@ndk, @ndk)
    [recipe, recorder]
  end

  def pin
    YAML.safe_load_file(File.join(RubyBuilder::ROOT, "inputs", "sources.yml")).fetch("mobile").fetch("ndk")
  end

  def unpacked_ndk
    File.join(@dir, "build", "tools", "android-ndk-#{pin.fetch('version')}")
  end

  def test_the_ndk_is_unpacked_from_its_pinned_download_for_the_computer_and_checked_against_its_revision
    recipe, recorder = android do |command|
      next unless command.first == "unzip"

      FileUtils.mkdir_p(unpacked_ndk)
      File.write(File.join(unpacked_ndk, "source.properties"), "Pkg.Desc = Android NDK\nPkg.Revision = #{pin.fetch('revision')}\n")
    end

    assert_equal unpacked_ndk, recipe.__send__(:ndk)
    assert_equal unpacked_ndk, recipe.__send__(:ndk)

    assert_equal [["unzip", "-q", "-o", "downloads/android-ndk-#{pin.fetch('version')}-linux.zip", "-d", File.join(@dir, "build", "tools")]], recorder.ran
  end

  def test_an_ndk_already_unpacked_is_not_unpacked_again
    FileUtils.mkdir_p(unpacked_ndk)
    File.write(File.join(unpacked_ndk, "source.properties"), "Pkg.Revision = #{pin.fetch('revision')}\n")
    recipe, recorder = android(host: "arm64-darwin")

    assert_equal unpacked_ndk, recipe.__send__(:ndk)
    assert_empty recorder.ran
  end

  def test_an_ndk_of_another_revision_than_the_pin_names_is_refused
    FileUtils.mkdir_p(unpacked_ndk)
    File.write(File.join(unpacked_ndk, "source.properties"), "Pkg.Revision = 1.0.0\n")
    recipe, = android

    error = assert_raises(RuntimeError) { recipe.__send__(:ndk) }

    assert_equal "#{unpacked_ndk} is NDK 1.0.0, not #{pin.fetch('revision')}", error.message
  end

  def test_the_ndks_llvm_tools_are_those_of_its_prebuilt_toolchain_and_read_the_rubys_files
    recipe, = ready

    assert_equal @tools, recipe.__send__(:tools)
    assert_equal Outfit::Binary::Readers.llvm(@tools), recipe.readers
    FileUtils.rm_rf(File.join(@ndk, "toolchains"))
    error = assert_raises(RuntimeError) { recipe.__send__(:tools) }
    assert_equal "#{@ndk} has no LLVM toolchain", error.message
  end

  def test_each_target_is_compiled_for_the_oldest_android_by_the_ndks_clang_with_its_own_triple
    recipe, = ready
    arm = targets.first

    assert_equal "aarch64-linux-android", recipe.__send__(:host_triple, arm)
    assert_equal File.join(@tools, "aarch64-linux-android34-clang"), recipe.compiler(arm)
    assert_equal({
"CC" => File.join(@tools, "aarch64-linux-android34-clang"),
"CXX" => File.join(@tools, "aarch64-linux-android34-clang++"),
"AR" => File.join(@tools, "llvm-ar"),
"RANLIB" => File.join(@tools, "llvm-ranlib"),
"CFLAGS" => "-O2 -fPIC",
}, recipe.__send__(:environment, arm))
  end

  def test_openssl_finds_the_ndks_clang_on_path_and_is_built_for_the_oldest_android
    recipe, = ready
    arm = targets.first

    environment = recipe.__send__(:openssl_environment, arm)

    assert_equal @ndk, environment.fetch("ANDROID_NDK_ROOT")
    assert_equal @tools, environment.fetch("PATH").split(File::PATH_SEPARATOR).first
    assert_equal ["-D__ANDROID_API__=34"], recipe.__send__(:openssl_options, arm)
  end

  def test_ruby_is_configured_for_android_with_libffi_and_16_kb_pages_and_the_ndks_jit_tools
    recipe, = ready
    arm = targets.first

    options = recipe.__send__(:target_options, arm, { libffi: "/ffi" })

    assert_equal [
      *RubyBuilder::Android::CONFIGURE,
      "--with-libffi-dir=/ffi",
      "CFLAGS=-O2 -fPIC -fno-strict-aliasing",
      "CPPFLAGS=-I/ffi/include",
      "LDFLAGS=-L/ffi/lib -Wl,-z,max-page-size=16384",
], options
    assert_equal RubyBuilder::Android.jit_options(arm, @tools), recipe.__send__(:jit_options, arm)
  end

  def test_libruby_is_copied_stripped_checked_and_given_the_program_that_runs_it
    recipe, recorder = ready
    root = File.join(@dir, "root")
    FileUtils.mkdir_p(File.join(root, "lib"))
    File.write(File.join(root, "lib", "libruby.so"), "libruby")
    File.chmod(0o444, File.join(root, "lib", "libruby.so"))

    library, program = recipe.__send__(:link, targets.first, root)

    package = File.join(@dir, "build", "aarch64-linux-android", "package")
    assert_equal [File.join(package, "libruby.so"), File.join(package, "librubyexe.so")], [library, program]
    assert_equal "libruby", File.read(library)
    assert recorder.ran?(File.join(@tools, "llvm-strip"), "--strip-unneeded", library)
    compile = recorder.ran.find { |command| command.first == File.join(@tools, "aarch64-linux-android34-clang") }
    assert_equal ["-fPIE", "-pie"], compile[1, 2]
    assert_includes compile, "-Wl,-rpath,$ORIGIN"
    assert_equal ["-o", program], compile.last(2)
  end

  # What llvm-readelf prints of a libruby.so that needs +needed+ and
  # whose run path is +runpath+, and of every other file, READELF's.
  def libruby_needing(needed, runpath: "$ORIGIN")
    dynamic = needed.map { |name| " 0x0000000000000001 (NEEDED)             Shared library: [#{name}]\n" }.join +
      " 0x000000000000001d (RUNPATH)            Library runpath: [#{runpath}]\n"
    readelf("-dW" => -> (command) { command.last.end_with?("/libruby.so") ? dynamic : READELF.fetch("-dW") })
  end

  def link_opt_in(answers)
    recipe, recorder = ready(answers, opt_in: true)
    root = File.join(@dir, "root")
    FileUtils.mkdir_p([File.join(root, "lib"), File.join(gmp = File.join(@dir, "build", "rubies", "aarch64-linux-android", "gmp-prefix", "lib"))])
    File.write(File.join(root, "lib", "libruby.so"), "libruby")
    File.write(File.join(gmp, "libgmp.so"), "libgmp")
    [recipe.__send__(:link, targets.first, root), recorder]
  end

  # An opt-in ruby's GMP goes beside libruby.so, which looks for it there
  # in a program an app starts as well as in the app.
  def test_an_opt_in_rubys_gmp_goes_beside_the_libruby_that_needs_it
    libraries, = link_opt_in(libruby_needing(%w[libgmp.so libc.so]))

    assert_equal %w[libruby.so librubyexe.so libgmp.so], libraries.map { |path| File.basename(path) }
    assert_equal 1, libraries.map { |path| File.dirname(path) }.uniq.size
    assert_equal "libgmp", File.read(libraries.last)
  end

  def test_an_opt_in_ruby_whose_libruby_needs_no_gmp_or_does_not_look_beside_itself_is_refused
    libruby = File.join(@dir, "build", "aarch64-linux-android", "package", "libruby.so")

    error = assert_raises(RuntimeError) { link_opt_in(libruby_needing(%w[libc.so])) }
    assert_equal "#{libruby} doesn't need libgmp.so, so its Ruby doesn't use GMP", error.message

    error = assert_raises(RuntimeError) { link_opt_in(libruby_needing(%w[libgmp.so libc.so], runpath: "/lib")) }
    assert_equal "#{libruby} does not look for libgmp.so beside itself: its run path is \"/lib\"", error.message
  end

  # Only the link of libruby.so takes the RUNPATH, and only where the ruby
  # holds GMP; the default ruby's libruby.so needs nothing beside it.
  def test_make_gives_libruby_a_run_path_to_its_own_folder_where_the_ruby_holds_gmp
    default, = ready
    opt_in, = ready(opt_in: true)

    assert_equal ["yes_cross_compiling="], default.__send__(:make_variables)
    assert_equal ["yes_cross_compiling=", "SOLIBS=$(MAINLIBS) -Wl,-rpath,'$$ORIGIN'"], opt_in.__send__(:make_variables)
    assert_equal @tools, opt_in.__send__(:gmp_environment).fetch("PATH").split(File::PATH_SEPARATOR).first
  end

  def test_a_library_that_needs_a_library_android_does_not_provide_is_refused
    recipe, = ready(readelf("-dW" => " 0x0000000000000001 (NEEDED)             Shared library: [libxml2.so.2]\n"))

    error = assert_raises(RuntimeError) { recipe.__send__(:check, "libruby.so") }

    assert_equal "libruby.so needs libraries Android does not provide: libxml2.so.2", error.message
  end

  def test_a_library_may_need_the_one_it_is_told_it_may
    recipe, = ready(readelf("-dW" => " 0x0000000000000001 (NEEDED)             Shared library: [libruby.so]\n"))

    assert_nil recipe.__send__(:check, "ext.so", also: "libruby.so")
  end

  def test_a_library_with_a_segment_aligned_to_less_than_16_kb_or_none_is_refused
    short = "  LOAD           0x000000 0x0000000000000000 0x0000000000000000 0x000100 0x000100 R   0x1000\n"
    recipe, = ready(readelf("-lW" => short))

    error = assert_raises(RuntimeError) { recipe.__send__(:check, "libruby.so") }
    assert_equal "libruby.so has a LOAD segment aligned to less than 16384 bytes: [4096]", error.message

    none, = ready(readelf("-lW" => ""))
    error = assert_raises(RuntimeError) { none.__send__(:check, "libruby.so") }
    assert_equal "libruby.so has a LOAD segment aligned to less than 16384 bytes: []", error.message
  end

  def test_a_program_that_does_not_look_for_libruby_beside_itself_is_refused
    recipe, = ready(readelf("-dW" => READELF.fetch("-dW").sub("[$ORIGIN]", "[/elsewhere]")))

    error = assert_raises(RuntimeError) { recipe.__send__(:program, targets.first, File.join(@dir, "package")) }

    assert_equal "#{File.join(@dir, 'package', 'librubyexe.so')} does not look for libruby.so beside itself: its run path is \"/elsewhere\"", error.message
  end

  def root_with(files)
    root = File.join(@dir, "root")
    files.each do |path, bytes|
      file = File.join(root, "lib", "ruby", path)
      FileUtils.mkdir_p(File.dirname(file))
      File.binwrite(file, bytes)
    end
    root
  end

  # Each extension is taken out of the tree for the AAR, under a name
  # that tells its path, once for each file's bytes.
  def test_each_elf_extension_is_copied_for_the_aar_under_its_path_and_taken_out_of_the_tree_once_for_each_content
    recipe, recorder = ready
    root = root_with("4.1.0/aarch64-linux-android/digest.so" => "#{ELF}a", "gems/4.1.0/gems/racc-1.8.1/lib/racc/cparse.so" => "#{ELF}b",
      "gems/4.1.0/extensions/aarch64-linux-android/4.1.0/racc-1.8.1/racc/cparse.so" => "#{ELF}b", "4.1.0/set.so" => "not elf")

    files, lines = recipe.__send__(:extension_files, targets.first, root)

    extensions = File.join(@dir, "build", "aarch64-linux-android", "extensions")
    assert_equal %w[
      liboutfittedrubyext.4.1.0.aarch64-linux-android.digest.so
      liboutfittedrubyext.gems.4.1.0.extensions.aarch64-linux-android.4.1.0.racc-1.8.1.racc.cparse.so
], files.map { |file| File.basename(file) }.sort
    assert_equal [extensions], files.map { |file| File.dirname(file) }.uniq
    assert_equal 3, lines.size
    assert_equal ["arm64-v8a"], lines.map { |line| line.split("\t").first }.uniq
    assert_path_exists File.join(root, "lib", "ruby", "4.1.0", "set.so")
    refute_path_exists File.join(root, "lib", "ruby", "4.1.0", "aarch64-linux-android", "digest.so")
    assert_equal 2, recorder.ran.count { |command| command.first(2) == [File.join(@tools, "llvm-strip"), "--strip-unneeded"] }
  end

  def test_two_extensions_that_would_have_one_name_are_refused
    recipe, = ready
    root = root_with("a.b/c.so" => "#{ELF}a", "a/b.c.so" => "#{ELF}b")

    error = assert_raises(RuntimeError) { recipe.__send__(:extension_files, targets.first, root) }

    assert_equal "lib/ruby/a.b/c.so and lib/ruby/a/b.c.so would both be liboutfittedrubyext.a.b.c.so", error.message
  end

  def test_the_aar_is_made_of_its_manifest_and_each_abis_libraries_by_the_computers_python
    recipe, recorder = ready
    libraries = targets.to_h do |target|
      file = File.join(@dir, "#{target.abi}.so")
      File.write(file, target.abi)
      [target, [file]]
    end

    recipe.__send__(:pack_aar, libraries, File.join(@dir, "stage", "OutfittedRuby.aar"))

    aar = File.join(@dir, "build", "aar")
    assert_equal RubyBuilder::Android::MANIFEST, File.read(File.join(aar, "AndroidManifest.xml"))
    assert_equal %w[arm64-v8a.so], Dir.children(File.join(aar, "jni", "arm64-v8a"))
    assert_equal %w[x86_64.so], Dir.children(File.join(aar, "jni", "x86_64"))
    assert_equal [["python3", "-m", "zipfile", "-c", File.expand_path(File.join(@dir, "stage", "OutfittedRuby.aar")), "AndroidManifest.xml", "jni"]], recorder.ran
  end

  # An app's build refuses a library whose minSdkVersion is above the app's,
  # so this is what stops an app that would fail on an older phone.
  def test_the_aars_manifest_gives_the_oldest_android_the_ruby_runs_on
    assert_includes RubyBuilder::Android::MANIFEST, '<uses-sdk android:minSdkVersion="34" />'
  end

  # Both ABIs hold the same lib/ruby but for the folder named for each
  # platform, so a file with two contents is one build's mistake.
  def test_a_file_that_differs_between_the_two_targets_is_refused
    recipe, = ready
    recipe.instance_variable_set(:@roots, targets.to_h do |target|
      root = File.join(@dir, target.abi)
      FileUtils.mkdir_p(File.join(root, "lib", "ruby"))
      File.write(File.join(root, "lib", "ruby", "set.rb"), target.abi)
      [target, root]
    end)

    error = assert_raises(RuntimeError) { recipe.__send__(:merge_trees, File.join(@dir, "stage")) }

    assert_equal "lib/ruby/set.rb differs between the Android targets", error.message
  end
end
