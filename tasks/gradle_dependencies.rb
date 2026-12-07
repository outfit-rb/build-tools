# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require "yaml"

# What CI's Gradle builds fetch, kept so that no check asks a server
# outside the project for it. The Android Gradle plugin and what it builds
# with come from Google's Maven repository and Maven Central, which answer
# a GitHub runner with 404 for files they hold and with 429 for minutes at
# a time (issues 27 and 280), and no number of tries makes a check that
# depends on them reliable. So one job per system (the
# gradle-dependencies workflow) fetches them once, with #seed, into a
# store that Actions caches; every job that runs Gradle restores that
# store, points Gradle's read-only dependency cache at it
# (READ_ONLY), and builds with --offline (.offline_arguments), which fails
# the build at once on anything the store lacks, never reaching a server.
#
# A read-only cache, not a copy in the Gradle home, because Gradle
# deletes what its home's cache has not used for 30 days, and a store
# restored after a month has used nothing.
#
# Every artifact Gradle takes, the plugins included, is checked against
# the SHA-256 in a verification-metadata.xml
# (https://docs.gradle.org/current/userguide/dependency_verification.html),
# so the bytes are pinned without keeping a jar in the repository:
# runtime/mobile/android/gradle's for the AAR project, and
# runtime/mobile/android-app-verification-metadata.xml for the template's
# project, which .verify puts in a generated project from CI's side, since
# what fledge android project writes is the product. Regenerate them with
# <tt>ruby tasks/gradle_dependencies.rb seed STORE --write</tt> on each
# system CI builds on, which adds what that system's build needs to a
# file that already has the others'.
class GradleDependencies
  ROOT = File.expand_path("..", __dir__)

  # The environment variable Gradle reads its read-only dependency cache's
  # folder from: the folder that holds +modules-2+.
  READ_ONLY = "GRADLE_RO_DEP_CACHE"

  # Where Gradle reads a project's verification metadata from.
  VERIFICATION = File.join("gradle", "verification-metadata.xml")

  # The metadata for the template's project, as CI builds it.
  APP_METADATA = File.join(ROOT, "runtime", "mobile", "android-app-verification-metadata.xml")

  # The two Gradle projects CI builds, and the tasks CI runs in each. The
  # store holds what every one of those tasks resolves, so a task a job
  # runs that is not here fails that job's --offline build.
  AAR_PROJECT = File.join(ROOT, "runtime", "mobile", "android")
  APP_TEMPLATE = File.join(ROOT, "lib", "fledge", "templates", "android")
  AAR_TASKS = %w[assembleRelease].freeze
  APP_TASKS = %w[assembleDebug assembleRelease bundleDebug bundleRelease].freeze

  # Gradle's own settings for a download that failed for a reason that is the
  # repository's (408, 429, any 5xx, a reset connection): seven tries, from
  # ten seconds apart, doubling, which is ten and a half minutes in all.
  # Only #seed downloads, so only #seed asks for patience.
  PATIENCE = <<~PROPERTIES
    systemProp.org.gradle.internal.repository.max.tentatives=7
    systemProp.org.gradle.internal.repository.initial.backoff=10000
  PROPERTIES

  # The values for the template's marks: any, since resolving the
  # dependencies reads none of them.
  MARKS = {
    "PROJECT_NAME" => "Seed",
    "APPLICATION_ID" => "org.example.seed",
    "VERSION_CODE" => "1",
    "VERSION_NAME" => "1.0",
    "NAME" => "Seed",
    "ICON" => "",
    "LOAD_EXTENSIONS" => "",
  }.freeze

  # The arguments that make Gradle use only its dependency cache, when
  # +env+ says a read-only cache holds the dependencies: none otherwise,
  # so that a developer's build still reaches the repositories.
  def self.offline_arguments(env = ENV)
    env.key?(READ_ONLY) ? ["--offline"] : []
  end

  # Puts the metadata for the template's project in +project+, a project
  # fledge android project wrote, unless the project has its own or its
  # Android Gradle plugin is not the one runtime/sources.yml pins, whose
  # dependencies the metadata lists.
  def self.verify(project, sources: File.join(ROOT, "runtime", "sources.yml"), metadata: APP_METADATA)
    target = File.join(project, VERIFICATION)
    return if File.exist?(target)

    plugin = File.read(File.join(project, "settings.gradle"))[/id 'com\.android\.application' version '([^']+)'/, 1]
    return unless plugin == YAML.safe_load_file(sources).dig("mobile", "agp")

    FileUtils.mkdir_p(File.dirname(target))
    FileUtils.cp(metadata, target)
  end

  # A seeder that runs Gradle with +runner+, which takes an environment
  # and a command and answers whether it succeeded, and says what it does
  # on +out+.
  def initialize(runner: -> (env, *command) { system(env, *command) }, out: $stdout, sources: File.join(ROOT, "runtime", "sources.yml"),
    metadata: APP_METADATA, aar_project: AAR_PROJECT, template: APP_TEMPLATE
  )
    @runner = runner
    @out = out
    @sources = sources
    @metadata = metadata
    @aar_project = aar_project
    @template = template
  end

  # Builds both projects, online and with Gradle patient, in a Gradle home
  # of its own, and writes the dependency cache that left, and the Gradle
  # distribution the wrapper unpacked, to +store+. A build that fails is
  # tried +tries+ times in all, in the same home, which keeps what each try
  # fetched. With +write+, Gradle writes the verification metadata of what
  # it fetched instead of checking it: into the AAR project's, and into
  # APP_METADATA. Raises when a build still fails.
  def seed(store, write: false, tries: 3)
    Dir.mktmpdir("gradle-seed") do |work|
      home = File.join(work, "home")
      FileUtils.mkdir_p(home)
      File.write(File.join(home, "gradle.properties"), PATIENCE)
      app = render_template(File.join(work, "app"))
      env = { "GRADLE_USER_HOME" => home, READ_ONLY => nil }
      flags = write ? ["--write-verification-metadata", "sha256"] : []
      wrapper = File.join(app, Gem.win_platform? ? "gradlew.bat" : "gradlew")
      write ? start_metadata(app) : GradleDependencies.verify(app, sources: @sources, metadata: @metadata)
      attempts(tries) { build_aar(env, wrapper, work, app, flags) }
      attempts(tries) { gradle(env, wrapper, "--project-dir", app, *flags, *APP_TASKS) }
      FileUtils.cp(File.join(app, VERIFICATION), @metadata) if write
      keep(home, store)
    end
  end

  # What a generation adds to is the metadata that exists, which has the
  # other systems' entries.
  private def start_metadata(app)
    return unless File.exist?(@metadata)

    FileUtils.mkdir_p(File.join(app, "gradle"))
    FileUtils.cp(@metadata, File.join(app, VERIFICATION))
  end

  # The template with fixed marks, with an empty AAR as the runtime.
  private def render_template(into)
    FileUtils.cp_r(@template, into)
    marks = MARKS.merge("AGP" => YAML.safe_load_file(@sources).dig("mobile", "agp"))
    Dir.glob("**/*", base: into).map { |name| File.join(into, name) }.select { |path| File.file?(path) && !path.end_with?(".jar") }.each do |path|
      text = File.read(path)
      File.write(path, text.gsub(/@@([A-Z_]+)@@/) { marks.fetch(Regexp.last_match(1)) }) if text.match?(/@@[A-Z_]+@@/)
    end
    FileUtils.mkdir_p(File.join(into, "libs"))
    FileUtils.mkdir_p(File.join(into, "fledge"))
    File.write(File.join(into, "fledge", "seed"), "")
    into
  end

  # The AAR project, with empty libraries for each ABI, and its AAR as the
  # app's runtime: the dependencies are the same whatever the libraries hold.
  private def build_aar(env, wrapper, work, app, flags)
    jni = File.join(work, "jniLibs")
    %w[arm64-v8a x86_64].each do |abi|
      FileUtils.mkdir_p(File.join(jni, abi))
      File.write(File.join(jni, abi, "libseed.so"), "")
    end
    out = File.join(work, "aar")
    built = gradle(env, wrapper, "--project-dir", @aar_project, "--project-cache-dir", File.join(work, "aar-cache"), *flags, *AAR_TASKS,
      "-Pfledge.jniLibs=#{jni}", "-Pfledge.buildDir=#{out}", "-Pfledge.agp=#{YAML.safe_load_file(@sources).dig('mobile', 'agp')}")
    return false unless built

    FileUtils.cp(Dir.glob(File.join(out, "outputs", "aar", "*-release.aar")).fetch(0), File.join(app, "libs", "FledgeRuby.aar"))
    true
  end

  private def gradle(env, wrapper, *arguments)
    @out.puts "gradle #{arguments.join(' ')}"
    @runner.call(env, wrapper, "--no-daemon", *arguments)
  end

  private def attempts(tries)
    passed = (1..tries).any? do |number|
      yield || (@out.puts("Try #{number} of #{tries} failed") && false)
    end
    raise "Gradle failed #{tries} times" unless passed
  end

  # The dependency cache without the lock files and cleanup record Gradle's
  # guide says not to copy, and the distributions the wrapper unpacked.
  private def keep(home, store)
    FileUtils.rm_rf(store)
    FileUtils.mkdir_p(store)
    FileUtils.cp_r(File.join(home, "caches", "modules-2"), File.join(store, "modules-2"))
    FileUtils.rm_f(Dir.glob(File.join(store, "modules-2", "{*.lock,gc.properties}")))
    FileUtils.cp_r(File.join(home, "wrapper"), File.join(store, "wrapper"))
  end
end

if $PROGRAM_NAME == __FILE__
  store, flag = ARGV.drop(1)
  abort "usage: ruby tasks/gradle_dependencies.rb seed STORE [--write]" unless ARGV.first == "seed" && store && [nil, "--write"].include?(flag)
  GradleDependencies.new.seed(File.expand_path(store), write: flag == "--write")
end
