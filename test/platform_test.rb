# frozen_string_literal: true

require_relative "test_helper"
require "outfit/platform"

# What Outfit::Platform says about each platform Outfit builds rubies for,
# and which of them a computer is.
class PlatformTest < Minitest::Test
  # Each platform's operating system, processor, and the oldest macOS or
  # glibc a ruby for it runs on.
  FACTS = {
    "arm64-darwin" => { os: "darwin", cpu: "aarch64", windows: false, musl: false, macos: "26.0", glibc: nil },
    "x86_64-linux" => { os: "linux", cpu: "x86_64", windows: false, musl: false, macos: nil, glibc: "2.28" },
    "aarch64-linux" => { os: "linux", cpu: "aarch64", windows: false, musl: false, macos: nil, glibc: "2.28" },
    "x86_64-linux-musl" => { os: "linux", cpu: "x86_64", windows: false, musl: true, macos: nil, glibc: nil },
    "aarch64-linux-musl" => { os: "linux", cpu: "aarch64", windows: false, musl: true, macos: nil, glibc: nil },
    "x64-mingw-ucrt" => { os: "windows", cpu: "x86_64", windows: true, musl: false, macos: nil, glibc: nil },
    "aarch64-mingw-ucrt" => { os: "windows", cpu: "aarch64", windows: true, musl: false, macos: nil, glibc: nil },
  }.freeze

  def facts_of(platform)
    {
      os: platform.os,
      cpu: platform.cpu,
      windows: platform.windows?,
      musl: platform.musl?,
      macos: platform.macos_minimum,
      glibc: platform.glibc_minimum,
    }
  end

  def test_every_platform_has_its_facts
    assert_equal FACTS.keys, Outfit::Platform.names
  end

  def test_each_platform_knows_its_operating_system_processor_and_oldest_systems
    FACTS.each do |name, facts|
      assert_equal facts, facts_of(Outfit::Platform.find(name)), name
    end
  end

  def test_a_platform_is_its_name_as_text
    assert_equal "x64-mingw-ucrt", Outfit::Platform.find("x64-mingw-ucrt").to_s
  end

  def test_a_name_that_is_no_platform_is_a_usage_error_that_lists_the_platforms
    error = assert_raises(Outfit::UsageError) { Outfit::Platform.find("riscv64-linux") }

    assert_equal "'riscv64-linux' is not a platform Outfit builds rubies for. Platforms: #{FACTS.keys.join(', ')}.", error.message
  end

  # The names RubyGems gives a computer: Gem::Platform.local on that
  # computer, written out so that every system checks every one.
  def test_a_computer_is_the_platform_that_names_its_rubygems_platform
    {
      "arm64-darwin-25" => "arm64-darwin",
      "x86_64-linux" => "x86_64-linux",
      "x86_64-linux-gnu" => "x86_64-linux",
      "aarch64-linux" => "aarch64-linux",
      "x86_64-linux-musl" => "x86_64-linux-musl",
      "aarch64-linux-musl" => "aarch64-linux-musl",
      "x64-mingw-ucrt" => "x64-mingw-ucrt",
      "aarch64-mingw-ucrt" => "aarch64-mingw-ucrt",
    }.each do |rubygems, name|
      assert_equal Outfit::Platform.find(name), Outfit::Platform.local(Gem::Platform.new(rubygems)), rubygems
    end
  end

  def test_a_computer_with_no_platform_of_outfits_is_an_error_that_lists_the_platforms
    error = assert_raises(Outfit::Error) { Outfit::Platform.local(Gem::Platform.new("x86_64-freebsd")) }

    assert_equal "Outfit builds no ruby for this computer's platform (x86_64-freebsd). Build on one it has: #{FACTS.keys.join(', ')}.", error.message
  end

  def test_this_computer_is_a_platform_when_it_is_asked_with_no_argument
    assert_includes Outfit::Platform.names, Outfit::Platform.local.name
  end
end
