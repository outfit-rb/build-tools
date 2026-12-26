# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/ios_slices"
require_relative "../tasks/ruby_builder"

# Whether a ruby left in tmp/ruby is reused or built again: the key
# of what it is built from, and the decision it makes, with no build.
class RubyBuilderKeyTest < Minitest::Test
  FILES = {
    "inputs/sources.yml" => "ruby: 4.0.0\n",
    "inputs/licenses.yml" => "components: []\n",
    "tasks/ruby_builder.rb" => "# builder\n",
    "tasks/ruby_builder/linux.rb" => "# linux\n",
    "lib/outfit/download.rb" => "# download\n",
    "patches/4.1/umask-permission-bits.patch" => "Subject: umask\n",
    "patches/openssl/3.5/portable-ruby-ssl-cert-file.patch" => "Subject: variable\n",
  }.freeze

  def setup
    @root = Dir.mktmpdir
    FILES.each { |name, text| write(name, text) }
    @work = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf([@root, @work])
  end

  def write(name, text)
    path = File.join(@root, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end

  def key(describing: "x86_64-linux on x86_64-linux, Outfit 1", toolchain: { "cc --version" => "cc 14" })
    RubyBuilder::Key.new(root: @root, describing:, toolchain:)
  end

  def builder
    RubyBuilder.new(platform: Outfit::Platform.find("x86_64-linux"), host: Outfit::Platform.find("x86_64-linux"), work: @work)
  end

  # Leaves a ruby in the work folder, as a build does: its files, and
  # the key file.
  def leave_runtime(builder, key)
    [builder.archive_path, *builder.assets.values.map { |name| File.join(@work, name) }].each { |file| File.write(file, "x") }
    File.write(builder.key_path, key.to_json)
  end

  def test_the_same_inputs_make_the_same_key
    assert_equal(key.parts, key.parts)
    assert_nil(key.mismatch(key.to_json))
  end

  def test_a_changed_pin_changes_the_key_and_names_the_pins
    recorded = key.to_json
    write("inputs/sources.yml", "ruby: 4.0.1\n")

    assert_equal("its pins changed since it was built", key.mismatch(recorded))
  end

  def test_a_changed_license_record_names_the_inputs
    recorded = key.to_json
    write("inputs/licenses.yml", "components: [ruby]\n")

    assert_equal("its inputs changed since it was built", key.mismatch(recorded))
  end

  # No ruby is built from what checks the phone rubies with ruby/spec.
  def test_the_pins_of_the_phone_check_leave_the_key_as_it_was
    write("inputs/phones.yml", "ios:\n  runtime: '26.5'\n")
    recorded = key.to_json
    write("inputs/phones.yml", "ios:\n  runtime: '27.0'\n")

    assert_nil(key.mismatch(recorded))
  end

  def test_a_changed_build_task_names_the_build_tasks
    recorded = key.to_json
    write("tasks/ruby_builder/linux.rb", "# linux, changed\n")

    assert_equal("its build tasks changed since it was built", key.mismatch(recorded))
  end

  # crypt.c is compiled into a default glibc Linux ruby's libruby.
  def test_a_changed_c_file_of_the_build_tasks_names_them
    recorded = key.to_json
    write("tasks/ruby_builder/crypt.c", "/* changed */\n")

    assert_equal("its build tasks changed since it was built", key.mismatch(recorded))
  end

  # A ruby holds Ruby with its platform's series of Outfit's patches
  # applied (RubyBuilder::Patches), so a patch that changed, from a move
  # of the patches submodule, say, builds it again.
  def test_a_changed_patch_names_the_patches
    recorded = key.to_json
    write("patches/4.1/umask-permission-bits.patch", "Subject: umask, changed\n")

    assert_equal("its patches changed since it was built", key.mismatch(recorded))
  end

  # A ruby's OpenSSL holds its platform's series of Outfit's patches to
  # OpenSSL's source, so a patch of those that changed builds it again.
  def test_a_changed_patch_to_openssl_names_the_patches
    recorded = key.to_json
    write("patches/openssl/3.5/portable-ruby-ssl-cert-file.patch", "Subject: variable, changed\n")

    assert_equal("its patches changed since it was built", key.mismatch(recorded))
  end

  def test_a_changed_library_file_the_build_uses_names_it
    recorded = key.to_json
    write("lib/outfit/download.rb", "# download 2\n")

    assert_equal("its library code changed since it was built", key.mismatch(recorded))
  end

  def test_a_new_file_among_the_inputs_changes_the_key
    recorded = key.to_json
    write("inputs/notices/extra/LICENSE", "\n")

    refute_nil(key.mismatch(recorded))
  end

  def test_the_toolchain_and_the_computer_are_inputs
    recorded = key.to_json

    assert_equal("its toolchain changed since it was built", key(toolchain: { "cc --version" => "cc 15" }).mismatch(recorded))
    assert_equal("its build changed since it was built", key(describing: "x86_64-linux on aarch64-linux, Outfit 1").mismatch(recorded))
  end

  def test_several_changes_are_all_named
    recorded = key.to_json
    write("inputs/sources.yml", "ruby: 4.0.1\n")
    write("tasks/ruby_builder.rb", "# builder 2\n")

    assert_equal("its pins and build tasks changed since it was built", key.mismatch(recorded))
  end

  def test_a_missing_or_unreadable_key_file_is_a_mismatch
    assert_equal("it records no key", key.mismatch(nil))
    assert_equal("it records no key", key.mismatch("not json"))
    assert_equal("it records no key", key.mismatch("{}"))
  end

  def test_a_runtime_built_from_the_same_inputs_is_reused
    builder = self.builder
    leave_runtime(builder, key)

    assert_nil(builder.rebuild_reason(key))
  end

  def test_a_runtime_built_from_other_inputs_is_built_again_and_says_why
    builder = self.builder
    leave_runtime(builder, key)
    write("inputs/sources.yml", "ruby: 4.0.1\n")

    assert_equal("its pins changed since it was built", builder.rebuild_reason(key))
  end

  def test_a_runtime_with_a_file_missing_is_built_again
    builder = self.builder
    leave_runtime(builder, key)
    File.delete(builder.assets.fetch(:sbom).then { |name| File.join(@work, name) })

    assert_match(/spdx\.json is not there\z/, builder.rebuild_reason(key))
  end

  def test_a_folder_with_no_runtime_is_built
    assert_match(/is not there\z/, builder.rebuild_reason(key))
  end

  def test_a_runtime_with_no_key_file_is_built_again
    builder = self.builder
    leave_runtime(builder, key)
    File.delete(builder.key_path)

    assert_equal("it records no key", builder.rebuild_reason(key))
  end

  def test_a_key_of_other_inputs_reads_only_their_files_and_values
    narrow = lambda do |pins|
      RubyBuilder::Key.new(root: @root, describing: "x86_64-linux on x86_64-linux", toolchain: {},
        inputs: { "recipe" => %w[tasks/ruby_builder/linux.rb] }, left_out: {}, values: { "pins" => pins })
    end
    recorded = narrow.call({ "ruby" => "4.0.0" }).to_json
    write("inputs/licenses.yml", "components: [two]\n")
    write("tasks/ruby_builder.rb", "# builder, changed\n")

    assert_nil(narrow.call({ "ruby" => "4.0.0" }).mismatch(recorded))
    assert_equal("its pins changed since it was built", narrow.call({ "ruby" => "4.0.1" }).mismatch(recorded))
    write("tasks/ruby_builder/linux.rb", "# linux, changed\n")

    assert_equal("its recipe changed since it was built", narrow.call({ "ruby" => "4.0.0" }).mismatch(recorded))
  end

  def test_a_value_may_not_take_the_name_of_another_input
    ["build", "toolchain", "pins"].each do |name|
      error = assert_raises(ArgumentError) do
        RubyBuilder::Key.new(root: @root, describing: "x", toolchain: {}, values: { name => "anything" })
      end

      assert_equal("a key's value #{name} has the name of another of its inputs", error.message)
    end
  end

  def test_the_digest_names_every_input_at_once
    before = key.digest
    write("inputs/licenses.yml", "components: [three]\n")

    assert_match(/\A\h{64}\z/, before)
    refute_equal(before, key.digest)
    assert_equal(key.digest, key.digest)
  end

  def test_the_toolchain_probes_name_a_tool_that_is_missing
    found = RubyBuilder::Key.toolchain([["no-such-tool", "--version"]])

    assert_equal({ "no-such-tool --version" => "not found" }, found)
  end

  def test_the_toolchain_is_the_first_line_each_probe_prints_or_that_it_failed
    found = RubyBuilder::Key.toolchain([[RbConfig.ruby, "-e", "puts 'first'; puts 'second'"], [RbConfig.ruby, "-e", "exit 1"]])

    assert_equal({ "#{RbConfig.ruby} -e puts 'first'; puts 'second'" => "first", "#{RbConfig.ruby} -e exit 1" => "failed" }, found)
  end

  # Listing visionOS's slices is a change to the key, and to the key of the
  # Ruby that a build keeps, while a ruby without them keeps the key it
  # had.
  def test_an_ios_ruby_probes_the_sdk_of_each_slice_it_holds
    probes = -> (*slices) { RubyBuilder::Key.probes(IosSlices.ruby(*slices), cc: "cc").filter_map { |command| command[2] if command[1] == "--sdk" } }

    assert_equal %w[iphoneos iphonesimulator], probes.call(*IosSlices::IOS)
    assert_equal %w[iphoneos iphonesimulator xros xrsimulator], probes.call(*IosSlices::IOS, *IosSlices::VISIONOS)
  end

  def test_a_visionos_ruby_probes_its_sdks_alone
    probes = RubyBuilder::Key.probes(RubyBuilder.platform("visionos"), cc: "cc")

    assert_equal ["xcodebuild", "xrsimulator"], [probes.first.first, probes.filter_map { |command| command[2] if command[1] == "--sdk" }.last]
    assert_empty probes.flatten.grep(/iphone/)
  end

  def test_each_platform_probes_its_own_toolchain
    probes = -> (name) { RubyBuilder::Key.probes(RubyBuilder.platform(name), cc: "cc") }

    assert_empty(probes.call("x64-mingw-ucrt"))
    ios = probes.call("ios").map { |command| command.join(" ") }

    assert_equal("xcodebuild -version", ios.first)
    assert_includes(ios, "xcrun --sdk iphoneos --show-sdk-build-version")
    assert_includes(ios, "xcrun --sdk iphonesimulator --show-sdk-build-version")
    assert_includes(ios, "#{RbConfig.ruby} --version")
    assert_empty(ios.grep(/rustc/))
    assert_equal([["rustc", "--version"]], probes.call("android"))
    assert_equal([["cc", "--version"], ["rustc", "--version"]], probes.call("x86_64-linux"))
  end
end
