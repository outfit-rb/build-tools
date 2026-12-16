# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "../tasks/gpl_planter"

# The GPL code that CI slips into an unpacked ruby, to prove that the
# license audit still refuses it: an extension in the platform's own
# format, where its Ruby keeps extensions, and a gem that declares
# GPL-3.0-only.
class GplPlanterTest < Minitest::Test
  NOTICE = "Licensed under the GNU General Public License, version 3"

  def setup
    @tree = Dir.mktmpdir("gpl-planter")
  end

  def teardown
    FileUtils.rm_rf(@tree)
  end

  def test_a_linux_ruby_gets_an_elf_shared_object
    ruby_in(@tree)

    assert_equal "lib/ruby/4.1.0/x86_64-linux/gpl_thing.so", plant("x86_64-linux")
    assert_equal Binaries.elf(needed: %w[libc.so.6], payload: NOTICE), File.binread(File.join(@tree, "lib/ruby/4.1.0/x86_64-linux/gpl_thing.so"))
  end

  def test_a_macos_ruby_gets_a_mach_o_bundle
    ruby_in(@tree)

    assert_equal "lib/ruby/4.1.0/arm64-darwin25/gpl_thing.bundle", plant("arm64-darwin")
    assert_equal Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], payload: NOTICE), File.binread(File.join(@tree, "lib/ruby/4.1.0/arm64-darwin25/gpl_thing.bundle"))
  end

  def test_a_windows_ruby_gets_a_pe_dll
    ruby_in(@tree)

    assert_equal "lib/ruby/4.1.0/x64-mingw-ucrt/gpl_thing.so", plant("x64-mingw-ucrt")
    assert_equal Binaries.pe(needed: %w[KERNEL32.dll], payload: NOTICE), File.binread(File.join(@tree, "lib/ruby/4.1.0/x64-mingw-ucrt/gpl_thing.so"))
  end

  def test_an_ios_ruby_gets_a_mach_o_bundle_in_the_first_slice_of_its_xcframework
    slice = File.join(@tree, "OutfittedRuby.xcframework", "ios-arm64")
    ruby_in(slice)

    extension = plant("ios")

    assert_equal "OutfittedRuby.xcframework/ios-arm64/lib/ruby/4.1.0/arm64-darwin/gpl_thing.bundle", extension
    assert_equal Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], payload: NOTICE), File.binread(File.join(@tree, extension))
    assert_path_exists(File.join(slice, "lib/ruby/gems/4.1.0/gems/copyleft-1.0.0/copyleft.rb"))
  end

  def test_an_android_ruby_gets_an_elf_shared_object_in_the_first_abi_s_folder
    ruby_in(@tree)

    extension = plant("android")

    assert_equal "lib/ruby/4.1.0/aarch64-linux-android/gpl_thing.so", extension
    assert_equal Binaries.elf(needed: %w[libc.so.6], payload: NOTICE), File.binread(File.join(@tree, extension))
  end

  def test_the_gem_declares_the_gpl_in_its_specification_and_carries_it_in_its_code
    ruby_in(@tree)

    plant("x86_64-linux")
    gems = File.join(@tree, "lib/ruby/gems/4.1.0")
    spec = Gem::Specification.load(File.join(gems, "specifications", "copyleft-1.0.0.gemspec"))

    assert_equal ["GPL-3.0-only"], spec.licenses
    assert_equal "1.0.0", spec.version.to_s
    assert_equal "# #{NOTICE}\n", File.read(File.join(gems, "gems", "copyleft-1.0.0", "copyleft.rb"))
  end

  def test_a_call_without_a_platform_or_a_folder_plants_nothing
    ruby_in(@tree)

    [[], ["x86_64-linux"], ["x86_64-linux", File.join(@tree, "no-such-folder")]].each do |argv|
      error = assert_raises(SystemExit) { capture_io { GplPlanter.new(argv).call } }

      assert_equal GplPlanter::USAGE, error.message
    end
    refute_path_exists(File.join(@tree, "lib/ruby/4.1.0/x86_64-linux"))
  end

  private def ruby_in(folder)
    FileUtils.mkdir_p([File.join(folder, "lib/ruby/4.1.0"), File.join(folder, "lib/ruby/gems/4.1.0/specifications")])
  end

  private def plant(platform)
    GplPlanter.new([platform, @tree]).call
  end
end
