# frozen_string_literal: true

require "open3"
require "tmpdir"
require_relative "test_helper"

# .github/scripts/alpine-packages.sh, which a musl job runs in Alpine to
# install the packages it needs: run as the job runs it, from a copy
# beside an inputs/sources.yml of the test's making, with an apk on PATH
# that records its arguments.
class AlpinePackagesScriptTest < Minitest::Test
  SCRIPT = File.expand_path("../.github/scripts/alpine-packages.sh", __dir__)
  BUILD_PACKAGES = %w[build-base gcc musl-dev make linux-headers rust cargo perl binutils file tar xz zstd patchelf git].freeze

  def test_the_build_installs_m4_where_the_pins_have_it
    status, installed, = run_script("build", pins: pins(BUILD_PACKAGES + %w[m4]))

    assert_predicate status, :success?
    assert_includes installed, "m4~1.4.20"
    assert_equal BUILD_PACKAGES.size + 1, installed.size
  end

  # A caller whose license map lists no GMP pins no m4, and its musl
  # rubies built before the build installed m4.
  def test_the_build_installs_the_rest_where_the_pins_have_no_m4
    status, installed, err = run_script("build", pins: pins(BUILD_PACKAGES))

    assert_predicate status, :success?, err
    assert_equal BUILD_PACKAGES.map { |name| "#{name}~1.4.20" }.sort, installed.sort
  end

  def test_the_build_fails_without_a_pin_of_any_other_package
    status, installed, err = run_script("build", pins: pins(BUILD_PACKAGES - %w[git] + %w[m4]))

    assert_equal 2, status.exitstatus
    assert_includes err, "pins no version of git under alpine-packages"
    assert_empty installed
  end

  def test_the_spec_check_fails_without_a_pin_of_tzdata
    status, installed, err = run_script("spec", pins: pins(BUILD_PACKAGES))

    assert_equal 2, status.exitstatus
    assert_includes err, "pins no version of tzdata under alpine-packages"
    assert_empty installed
  end

  def test_the_spec_check_leaves_m4_out_where_the_pins_have_it
    status, installed, err = run_script("spec", pins: pins(BUILD_PACKAGES + %w[m4 tzdata]))

    assert_predicate status, :success?, err
    refute_includes installed, "m4~1.4.20"
  end

  def test_an_unknown_role_fails
    status, installed, err = run_script("deliver", pins: pins(BUILD_PACKAGES))

    assert_equal 2, status.exitstatus
    assert_includes err, "unknown role deliver"
    assert_empty installed
  end

  private def pins(names) = names.to_h { |name| [name, "1.4.20-r1"] }

  # Runs the script for a role and answers its status, the arguments apk
  # got (none when apk never ran), and its standard error.
  private def run_script(role, pins:)
    Dir.mktmpdir("alpine-packages") do |root|
      FileUtils.mkdir_p(File.join(root, ".github", "scripts"))
      FileUtils.cp(SCRIPT, File.join(root, ".github", "scripts"))
      FileUtils.mkdir_p(File.join(root, "inputs"))
      File.write(File.join(root, "inputs", "sources.yml"), { "alpine-packages" => pins }.to_yaml)
      bin = File.join(root, "bin")
      FileUtils.mkdir_p(bin)
      File.write(File.join(bin, "apk"), "#!/bin/sh\nprintf '%s\\n' \"$@\" >> \"#{root}/apk.log\"\n")
      FileUtils.chmod(0o755, File.join(bin, "apk"))
      path = [bin, ENV.fetch("PATH")].join(File::PATH_SEPARATOR)
      _out, err, status = Open3.capture3({ "PATH" => path }, "sh", File.join(root, ".github", "scripts", "alpine-packages.sh"), role)
      log = File.join(root, "apk.log")
      arguments = File.exist?(log) ? File.readlines(log, chomp: true) : []
      [status, arguments - %w[add --no-cache], err]
    end
  end
end
