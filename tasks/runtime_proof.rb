# frozen_string_literal: true

require "bundler"
require "fileutils"
require "open3"
require "rbconfig"
require_relative "parity"

# The proof before the push of a commit that changes a runtime, or the
# Ruby a parity check compares one with (CONTRIBUTING.md, "Before a
# push"): on a computer of the platform, the checks of CI's that run an
# app built from the changed runtime, each by the task CI runs it with.
# For a desktop platform, every change runs the smoke tier: the runtime,
# built as CI builds it unless FLEDGE_RUNTIME_DIR is set to a folder of
# one, and the built-app tests (test/integration/built_app_test.rb), which
# build apps from it and run each away from the folder it was built in,
# with nothing of the computer's Ruby in reach. A change also runs each
# check whose files it touches (CHECKS): the parity check
# (tasks/parity.rb), and the licensing page's integration test with
# LLVM's readers, as the gate runs it. For +android+, on an x86-64 Linux
# computer with KVM, under MISE_ENV=android: the glibc Linux runtime that
# is the reference, the Android runtime, and the mobile parity check and
# ruby/spec in an emulator, as CI's x86_64 Linux leg runs them.
class RuntimeProof
  ROOT = File.expand_path("..", __dir__)

  # Raised when a step fails, naming it.
  class Failed < StandardError; end

  # The files of the runtime's build and of fledge build, which every
  # check that builds an app from the runtime reads.
  BUILDS = %w[
    .github/scripts/glibc-runtime.sh
    Gemfile
    Gemfile.lock
    README.rdoc
    exe/**/*
    fledge.gemspec
    lib/**/*
    runtime/launcher/**/*
    runtime/rubygems/**/*
    runtime/sources.yml
    tasks/download_cache.rb
    tasks/release_archive.rb
    tasks/ruby_archive.rb
    tasks/runtime_builder.rb
    tasks/runtime_builder/**/*
    tasks/runtime_proof.rb
  ].freeze

  # The probe app and the gem-shaped apps, and the code that builds them
  # as the parity check runs it.
  PROBES = %w[
    tasks/parity.rb
    tasks/parity/**/*
    test/fixtures/my_cool_app/**/*
    test/fixtures/my_cool_app_without_ledger/**/*
    test/fixtures/parity/**/*
  ].freeze

  # The code of the license audit, which the runtime builder loads, and
  # its records, which it writes the notices and SBOM of every runtime and
  # app from, and which the licensing page is made from.
  AUDIT_CODE = %w[
    tasks/license_audit.rb
    tasks/license_audit/**/*
  ].freeze
  AUDIT = ["runtime/licenses.yml", *AUDIT_CODE].freeze

  # The files rake loads, which the check that runs a test through it
  # reads besides the test: Rakefile, every tasks/*.rake it imports, and
  # the Ruby they require when they load. The gem's files are in BUILDS.
  RAKE = %w[
    Gemfile
    Gemfile.lock
    README.rdoc
    Rakefile
    fledge.gemspec
    tasks/*.rake
    tasks/lint_files.rb
    tasks/ruby_header.rb
    tasks/test_tiers.rb
  ].freeze

  # The files each of the proof's checks beyond the smoke tier reads, as
  # globs, found by reading what each check builds, runs, loads, and
  # compares:
  #
  # +:parity+ builds the probe and the gem-shaped apps from the runtime
  # and compares each with the Ruby the runtime came from, in the mise
  # environment that puts 7-Zip on its PATH, loading the license audit
  # with the runtime builder. +:licensing_page+ runs the licensing page's
  # integration test through rake, which reads the audit, its map of
  # licenses, and the page and the audited findings it writes, the CA bundles the test
  # writes into its runtimes, the library the test helper loads, and the
  # runtime builder's code that unpacks LLVM's readers.
  #
  # A file in none of these runs the smoke tier alone.
  CHECKS = {
    parity: [*BUILDS, *PROBES, *AUDIT_CODE, "mise.toml", "test/fixtures/bundled_with/**/*"],
    licensing_page: [
      *AUDIT,
      *RAKE,
      "docs/reference/licensing.md",
      "lib/**/*",
      "runtime/audited.yml",
      "runtime/notices/**/*",
      "runtime/sources.yml",
      "tasks/download_cache.rb",
      "tasks/licensing_page.rb",
      "tasks/runtime_builder.rb",
      "tasks/runtime_builder/recipe.rb",
      "tasks/runtime_builder/windows.rb",
      "tasks/runtime_proof.rb",
      "test/fixtures/cacert-curl.pem",
      "test/fixtures/cacert-jdx.pem",
      "test/integration/licensing_page_test.rb",
      "test/support/**/*",
      "test/test_helper.rb",
    ],
  }.freeze

  attr_reader :platform

  # +platform+ is a desktop platform's name, or +android+; +runtimes+
  # the folder that holds the runtime already built, or nil to build it.
  # +changed+ lists the files the change to prove touches, relative to
  # the checkout (FastCheck#changed), or is nil when they are not known;
  # #checks reads them. +host+ is the computer the proof runs on, a
  # Fledge::Platform, which decides whether the runtime builds here.
  def initialize(platform: Fledge::Platform.local.name, runtimes: ENV.fetch("FLEDGE_RUNTIME_DIR", nil),
    work: File.join(ROOT, "tmp", "proof"), out: $stdout, changed: nil, host: Fledge::Platform.local
  )
    @host = host
    @platform = RuntimeBuilder.platform(platform)
    @runtimes = File.expand_path(runtimes) unless runtimes.to_s.empty?
    @work = work
    @out = out
    @changed = changed
  end

  # The checks beyond the smoke tier that the change reaches (CHECKS), in
  # the order the proof runs them: every check when the files are not
  # known, as in a GitHub Actions job, after the push.
  def checks
    return CHECKS.keys if @changed.nil? || @changed.empty?

    CHECKS.select { |_, globs| @changed.any? { |file| globs.any? { |glob| File.fnmatch?(glob, file, File::FNM_PATHNAME) } } }.keys
  end

  # The command that builds the runtime for +platform+ (a
  # Fledge::Platform or Mobile::Platform) as CI's legs do on
  # the computer +host+ (a Fledge::Platform), or raises Failed with what
  # to do instead where no command here can. +sources+ is the path of
  # runtime/sources.yml, which says where a Windows runtime builds.
  def self.build_command(platform, host: Fledge::Platform.local, sources: File.join(ROOT, "runtime", "sources.yml"))
    name = platform.name
    if name == "android" then [RbConfig.ruby, "tasks/runtime_builder.rb", name]
    elsif platform.is_a?(Fledge::Platform) && platform.windows?
      hosts = RuntimeBuilder.new(platform:, host:, sources:).hosts
      return [RbConfig.ruby, "tasks/runtime_builder.rb", name] if host.name == name && hosts.include?(name)

      raise Failed, "the runtime proof needs a runtime for #{name}, which does not build here: " \
        "it builds on #{hosts.join(', ')} (ruby tasks/runtime_builder.rb #{name}); build it there and name its folder in FLEDGE_RUNTIME_DIR"
    elsif platform.is_a?(Fledge::Platform) && platform.musl?
      raise Failed, "the runtime proof needs a runtime for #{name}, which does not build here: " \
        "it builds in CI's Alpine image (ci.yml's Linux legs); name a runtime's folder in FLEDGE_RUNTIME_DIR"
    elsif platform.is_a?(Fledge::Platform) && platform.os == "linux"
      ["bash", ".github/scripts/glibc-runtime.sh", name]
    elsif platform.is_a?(Fledge::Platform)
      [RbConfig.ruby, "tasks/runtime_builder.rb", name]
    else
      raise Failed, "no proof here for #{name}"
    end
  end

  # Runs every step, and raises Failed at the first that fails.
  def call
    FileUtils.rm_rf(@work)
    FileUtils.mkdir_p(@work)
    (platform.name == "android") ? android : desktop
    @out.puts "✅ the runtime proof of #{platform} passed"
  end

  private def desktop
    runtimes = @runtimes ? found(@runtimes) : build(platform)
    env = { "FLEDGE_RUNTIME_DIR" => runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1" }
    reached = checks
    step("the built-app tests", env.merge("FLEDGE_REQUIRE_RUNTIME" => "1", "TEST" => "test/integration/built_app_test.rb"),
      "bundle", "exec", "rake", "test:integration", bundled: true)
    step("rake parity", env, RbConfig.ruby, "tasks/parity.rb", bundled: true) if reached.include?(:parity)
    licensing_page if reached.include?(:licensing_page)
  end

  # The Android SDK, which the Android runtime's Gradle build of its AAR
  # needs (RuntimeBuilder::Android#pack_aar), then the glibc Linux
  # runtime the Android checks compare with, then the Android runtime,
  # each into tmp/runtime unless FLEDGE_RUNTIME_DIR names a folder that
  # holds both.
  private def android
    raise Failed, "the Android proof needs MISE_ENV=android (CONTRIBUTING.md, \"Android on Linux\")" unless ENV["MISE_ENV"] == "android"

    step("the Android SDK", {}, "bin/android-sdk")
    runtimes = @runtimes || [Fledge::Platform.find("x86_64-linux"), platform].map { |each| build(each) }.last
    env = { "BUNDLETOOL" => capture(RbConfig.ruby, ".github/scripts/fetch_pin.rb", "mobile", "bundletool") }
    %w[tasks/mobile_parity.rb tasks/ruby_spec.rb].each do |task|
      step("#{task} android-build", env, RbConfig.ruby, task, "android-build", runtimes, bundled: true)
      step("#{task} android", env, "bin/android-emulator", "google_apis", "--", RbConfig.ruby, task, "android", bundled: true)
    end
  end

  # The folder +runtimes+, which FLEDGE_RUNTIME_DIR is set to, when it
  # holds the runtime of the platform; otherwise raises Failed: a proof
  # with no runtime to prove has nothing to run, and passes none of its
  # checks.
  private def found(runtimes)
    archive = File.join(runtimes, Fledge::Runtimes.file_name(platform))
    return runtimes if File.file?(archive)

    raise Failed, "the runtime proof needs a runtime for #{platform}: #{runtimes} holds no #{File.basename(archive)}; " \
      "build one and name its folder in FLEDGE_RUNTIME_DIR"
  end

  private def build(each)
    step("the #{each} runtime", {}, *RuntimeProof.build_command(each, host: @host))
    File.join(ROOT, "tmp", "runtime")
  end

  # The licensing page's integration test, with LLVM's readers from the
  # llvm-mingw runtime/sources.yml pins, as the gate runs it, where that
  # pin has a build for this computer. The runtime builder unpacks it, as
  # it does for a Windows runtime's build: a tarball for a Unix computer,
  # and for Windows a zip file, which tar cannot read.
  private def licensing_page
    host = runtime_builder.host.name
    return @out.puts("⚠️ no llvm-mingw for #{host}: the licensing page's test is the gate's, in CI") unless
      runtime_builder.sources.dig("llvm-mingw", "hosts", host)

    llvm = RuntimeBuilder::Windows.new(builder: runtime_builder, build_dir: @work).unpack_toolchain
    readers = {
      "FLEDGE_LLVM" => File.join(llvm, "bin"),
      "FLEDGE_REQUIRE_READERS" => "1",
      "TEST" => "test/integration/licensing_page_test.rb",
    }
    step("the licensing page's test", readers, "bundle", "exec", "rake", "test:integration", bundled: true)
  end

  # Runs +command+ from the checkout with +env+, in the environment the
  # rake that started this had before bundle exec (as CI's steps run),
  # or in this one's when +bundled+.
  private def step(label, env, *command, bundled: false, chdir: ROOT)
    @out.puts "== #{label}"
    run = -> { system(env, *command, chdir:) }
    ok = bundled ? run.call : Bundler.with_original_env(&run)
    raise Failed, "#{label} failed: #{command.join(' ')}" unless ok
  end

  # The runtime builder that unpacks the pins this computer's proof
  # reads.
  private def runtime_builder = @runtime_builder ||= RuntimeBuilder.new

  private def capture(*command, env: {}, chdir: ROOT)
    out, status = Bundler.with_original_env { Open3.capture2(env, *command, chdir:) }
    raise Failed, "#{command.join(' ')} failed" unless status.success?

    out.strip
  end
end
