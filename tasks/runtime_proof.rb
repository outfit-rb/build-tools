# frozen_string_literal: true

require "bundler"
require "fileutils"
require "open3"
require "rbconfig"
require_relative "parity"

# The proof before the push of a commit that changes a runtime, or the
# Ruby a parity check compares one with (CONTRIBUTING.md, "Before a
# push"): on a computer of the platform, the checks of CI's that run an
# app built from the changed runtime, each by the script or task CI runs
# it with. For a desktop platform, every change runs the smoke tier: the
# runtime, built as CI's Runtime job builds it unless FLEDGE_RUNTIME_DIR
# is set to a folder of one, and Delivery of hello with its parity probe
# (.github/scripts/deliver.sh), as the Delivery jobs run it. A change
# also runs each check whose files it touches (CHECKS): the parity check
# (tasks/parity.rb); Delivery of the gem-shaped app with its parity
# probe, and of fledge build --from (prepare-from.sh, then
# deliver-from.sh), but on Windows (below); and the licensing page's
# integration test with LLVM's readers, as the gate runs it. For
# +android+, on an x86-64 Linux computer with KVM, under
# MISE_ENV=android: the glibc Linux runtime that is the reference, the
# Android runtime, and the mobile parity check and ruby/spec in an
# emulator, as the Mobile apps (Android) and ruby/spec jobs run them.
class RuntimeProof
  ROOT = File.expand_path("..", __dir__)

  # deliver.ps1 has run only on CI's Windows runners, and
  # deliver-from.ps1 needs a runner's RUNNER_TEMP and installs the app it
  # builds, so on Windows the proof runs neither, and leaves Windows
  # Delivery to CI.
  WINDOWS_DELIVERY = "⚠️ Delivery on Windows is CI's: deliver.ps1 and deliver-from.ps1 have run only on its runners"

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
  # as the proof's checks run them.
  PROBES = %w[
    tasks/parity.rb
    tasks/parity/**/*
    test/fixtures/my_cool_app/**/*
    test/fixtures/my_cool_app_without_sqlite3/**/*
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
  # with the runtime builder. +:gem_delivery+ delivers the probe as a
  # gem-shaped app, and my_cool_app, reading the notices and SBOM the
  # audit wrote into each app. +:from_delivery+ packs this checkout as
  # the gem that prepare-from.sh builds the builder app from, and runs
  # that app on a game, with the status deliver-from.sh reads from
  # ci.yml. +:licensing_page+ runs the licensing page's integration test
  # through rake, which reads the audit, its map of licenses, and the
  # page and the audited findings it writes, the CA bundles the test
  # writes into its runtimes, the library the test helper loads, and the
  # runtime builder's code that unpacks LLVM's readers.
  #
  # A file in none of these runs the smoke tier alone.
  CHECKS = {
    parity: [*BUILDS, *PROBES, *AUDIT_CODE, "mise.toml", "test/fixtures/bundled_with/**/*"],
    gem_delivery: [*BUILDS, *PROBES, *AUDIT, ".github/scripts/deliver.sh", "runtime/notices/**/*"],
    from_delivery: [
      *BUILDS,
      ".github/scripts/deliver-from.sh",
      ".github/scripts/prepare-from.sh",
      ".github/workflows/ci.yml",
      "test/fixtures/from/**/*",
    ],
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
  # #checks reads them.
  def initialize(platform: Fledge::Platform.local.name, runtimes: ENV.fetch("FLEDGE_RUNTIME_DIR", nil),
    work: File.join(ROOT, "tmp", "proof"), out: $stdout, changed: nil
  )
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
  # Fledge::Platform or Mobile::Platform) as CI's Runtime jobs do on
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
        "it builds in CI's Alpine image (ci.yml, runtime-musl); name a runtime's folder in FLEDGE_RUNTIME_DIR"
    elsif platform.is_a?(Fledge::Platform) && platform.os == "linux"
      ["bash", ".github/scripts/glibc-runtime.sh", name]
    elsif platform.is_a?(Fledge::Platform)
      [RbConfig.ruby, "tasks/runtime_builder.rb", name]
    else
      raise Failed, "no proof here for #{name}"
    end
  end

  # The env ci.yml sets for every job, which its anchors' aliases
  # repeat steps in.
  def self.workflow_env
    YAML.safe_load_file(File.join(ROOT, ".github", "workflows", "ci.yml"), aliases: true).fetch("env")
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
    deliver_hello(env, runtimes)
    step("rake parity", env, RbConfig.ruby, "tasks/parity.rb", bundled: true) if reached.include?(:parity)
    deliver_gem_app(env, runtimes) if reached.include?(:gem_delivery)
    deliver_from(env) if reached.include?(:from_delivery)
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
    step("the #{each} runtime", {}, *RuntimeProof.build_command(each))
    File.join(ROOT, "tmp", "runtime")
  end

  # Delivery of hello with the parity probe, as the Delivery jobs run it
  # on what the Build job built: the smoke tier's app.
  private def deliver_hello(env, runtimes)
    return @out.puts(WINDOWS_DELIVERY) if platform.windows?

    dist = File.join(@work, "dist")
    ["examples/hello", Parity::PROBE].each { |app| build_app(env, dist, app) }
    deliver_archive(dist, "Hello", "Parity", capture(reference(runtimes), "examples/hello/main.rb"))
  end

  # Delivery of the gem-shaped app, with the parity probe as its
  # program, as the Delivery jobs run it on what the Build job built.
  private def deliver_gem_app(env, runtimes)
    return @out.puts(WINDOWS_DELIVERY) if platform.windows?

    dist = File.join(@work, "dist")
    bundle_probe = Parity.gem_probe(File.join(@work, "parity-bundle"), name: "ParityBundle", source: Parity.gem_app(platform.name))
    gem_app = Parity.gem_app(platform.name)
    [bundle_probe, gem_app].each { |app| build_app(env, dist, app) }
    examples_bundle = { "BUNDLE_PATH" => File.join(@work, "examples-bundle") }
    step("bundle install for #{File.basename(gem_app)}", examples_bundle, "bundle", "install", chdir: gem_app)
    expected = capture("bundle", "exec", "ruby", "exe/my_cool_app", env: examples_bundle, chdir: gem_app)
    deliver_archive(dist, "MyCoolApp", "ParityBundle", expected)
  end

  private def build_app(env, dist, app)
    step("fledge build #{File.basename(app)}", env, RbConfig.ruby, "-I", "lib", "exe/fledge", "build", "-o", dist, app, bundled: true)
  end

  # deliver.sh on the app +name+ and its +probe+, both built into +dist+,
  # which must print +line+.
  private def deliver_archive(dist, name, probe, line)
    archive, probe_archive = [name, probe].map { |each| File.join(dist, "#{each}-#{platform}#{platform.archive_extension}") }
    step("deliver.sh #{name}", {}, "sh", ".github/scripts/deliver.sh", archive, probe_archive, line)
  end

  # The Ruby the runtime came from, which hello must print as under
  # ruby main.rb.
  private def reference(runtimes)
    parity = Parity.new(platform:, work: File.join(@work, "reference"), runtimes:)
    FileUtils.mkdir_p(File.join(@work, "reference"))
    parity.unpack_reference
  end

  # Delivery of fledge build --from: the builder app prepare-from.sh
  # builds into dist/, run by deliver-from.sh on the game.
  # The script reads the status a refusal exits with from the
  # workflow's env, which ci.yml sets once for every job.
  private def deliver_from(env)
    return @out.puts(WINDOWS_DELIVERY) if platform.windows?

    step("prepare-from.sh", env, "sh", ".github/scripts/prepare-from.sh", File.join(@work, "from"), platform.name)
    builder = File.join(ROOT, "dist", "Builder-#{platform}#{platform.archive_extension}")
    game = File.join(ROOT, "test", "fixtures", "from", "game")
    refuses = RuntimeProof.workflow_env.slice("FROM_REFUSES_A_BAD_APP_WITH")
    step("deliver-from.sh", refuses, "sh", ".github/scripts/deliver-from.sh", platform.name, builder, game)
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
