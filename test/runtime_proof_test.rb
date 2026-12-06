# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/runtime_proof"

# The proof before a runtime change's push runs CI's own scripts, never
# copies of them (CONTRIBUTING.md, "Before a push").
class RuntimeProofTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  MAC = Fledge::Platform.find("arm64-darwin")

  def build_command(name, host: MAC)
    RuntimeProof.build_command(RuntimeBuilder.platform(name), host:)
  end

  # A glibc Linux runtime is built in the image CI's Runtime job builds
  # it in, by the same script; a Mac's and Android's by the builder.
  def test_builds_each_runtime_as_cis_runtime_jobs_do
    assert_equal ["bash", ".github/scripts/glibc-runtime.sh", "x86_64-linux"], build_command("x86_64-linux")
    assert_equal ["bash", ".github/scripts/glibc-runtime.sh", "aarch64-linux"], build_command("aarch64-linux")
    assert_equal [RbConfig.ruby, "tasks/runtime_builder.rb", "arm64-darwin"], build_command("arm64-darwin")
    assert_equal [RbConfig.ruby, "tasks/runtime_builder.rb", "android"], build_command("android")
  end

  # Windows runtimes are built on Linux, and musl ones in CI's Alpine
  # image, so the proof there takes a runtime already built.
  def test_a_runtime_built_elsewhere_is_named_by_its_folder
    %w[x64-mingw-ucrt aarch64-mingw-ucrt x86_64-linux-musl].each do |name|
      error = assert_raises(RuntimeProof::Failed) { build_command(name) }

      assert_includes error.message, "FLEDGE_RUNTIME_DIR", name
    end
  end

  # A Windows runtime whose Ruby is built from source builds on a Windows
  # computer of its own platform, where the proof runs its apps, and
  # nowhere else.
  def test_a_windows_runtime_whose_ruby_is_built_from_source_builds_on_its_own_windows
    Dir.mktmpdir do |dir|
      sources = YAML.safe_load_file(File.join(ROOT, "runtime", "sources.yml"))
      sources.fetch("ruby").fetch("platforms")["x64-mingw-ucrt"] = { "build" => "fledge" }
      path = File.join(dir, "sources.yml")
      File.write(path, YAML.dump(sources))
      x64 = Fledge::Platform.find("x64-mingw-ucrt")

      assert_equal [RbConfig.ruby, "tasks/runtime_builder.rb", "x64-mingw-ucrt"], RuntimeProof.build_command(x64, host: x64, sources: path)
      error = assert_raises(RuntimeProof::Failed) { RuntimeProof.build_command(x64, host: MAC, sources: path) }
      assert_includes error.message, "builds on x64-mingw-ucrt"
    end
  end

  # deliver-from.sh reads the status a refusal exits with from the
  # workflow's env, which the proof takes from ci.yml.
  def test_takes_the_workflows_env_from_ci_yml
    assert_equal "1", RuntimeProof.workflow_env.fetch("FROM_REFUSES_A_BAD_APP_WITH")
  end

  # Each of CI's scripts the proof runs is one ci.yml runs, so the proof
  # and CI cannot drift apart into two copies.
  def test_runs_only_scripts_ci_runs
    proof = File.read(File.join(ROOT, "tasks", "runtime_proof.rb"))
    ci = File.read(File.join(ROOT, ".github", "workflows", "ci.yml"))
    scripts = proof.scan(%r{\.github/scripts/[\w.-]+}).uniq

    assert_operator scripts.size, :>=, 5
    scripts.each do |script|
      assert_path_exists File.join(ROOT, script)
      assert_includes ci, script
    end
  end

  # A proof that records the steps it would run, rather than running them.
  class Recording < RuntimeProof
    def steps = @steps ||= []

    private def step(label, *)
      steps << label
    end

    private def capture(*) = ""

    private def reference(*) = "ruby"

    # The licensing page's step needs LLVM's readers, which only some
    # computers have a pin for; the tests check whether the proof runs it.
    private def licensing_page
      steps << "the licensing page's test"
    end
  end

  # +file+, and the files, relative to the checkout, that it requires
  # with require_relative at the top level, and what they require, as the
  # Ruby that loads +file+ loads them.
  def loaded_by(file, seen = [])
    return seen if seen.include?(file)

    seen << file
    path = File.join(ROOT, file)
    File.read(path).scan(/^require_relative "([^"]+)"/).flatten.each do |name|
      required = File.expand_path("#{name.delete_suffix('.rb')}.rb", File.dirname(path))
      loaded_by(required.delete_prefix("#{ROOT}/"), seen) if File.file?(required)
    end
    seen
  end

  def proof(changed, platform: "x86_64-linux", runtimes: nil)
    Recording.new(platform:, runtimes:, work: Dir.mktmpdir, out: StringIO.new, changed:)
  end

  # What every runtime change runs: the runtime built, and hello
  # delivered from it.
  SMOKE = ["the x86_64-linux runtime", "fledge build hello", "fledge build parity", "deliver.sh Hello"].freeze

  # A change no check reads runs the smoke tier alone.
  def test_a_change_no_check_reads_runs_the_smoke_tier_alone
    %w[CHANGELOG.md docs/guide/index.md runtime/upstreams.yml].each do |file|
      proof = proof([file])
      proof.call

      assert_empty proof.checks, file
      assert_equal SMOKE, proof.steps, file
    end
  end

  # Each area of a runtime that a check reads selects that check, and
  # only the checks that read it, found by reading what each runs: parity
  # builds and runs the probe and the gem-shaped apps against the Ruby the
  # runtime came from; Delivery of the gem-shaped app unpacks the app and
  # reads the notices the audit wrote into it; Delivery of build --from
  # runs the builder app; the licensing page reads the audit's records.
  CHECKS_BY_FILE = {
    "runtime/launcher/unix.c" => %i[parity gem_delivery from_delivery],
    "runtime/rubygems/operating_system.rb" => %i[parity gem_delivery from_delivery],
    "runtime/sources.yml" => %i[parity gem_delivery from_delivery licensing_page],
    "tasks/runtime_builder/unix.rb" => %i[parity gem_delivery from_delivery],
    "lib/fledge/cli.rb" => %i[parity gem_delivery from_delivery licensing_page],
    "lib/fledge/binary/elf.rb" => %i[parity gem_delivery from_delivery licensing_page],
    "tasks/parity.rb" => %i[parity gem_delivery],
    "tasks/parity/windowed.rb" => %i[parity gem_delivery],
    "test/fixtures/parity/main.rb" => %i[parity gem_delivery],
    "test/fixtures/bundled_with/Gemfile.lock" => %i[parity],
    "test/fixtures/my_cool_app/Gemfile.lock" => %i[parity gem_delivery],
    ".github/scripts/deliver.sh" => %i[gem_delivery],
    "runtime/licenses.yml" => %i[gem_delivery licensing_page],
    "runtime/notices/zlib/LICENSE" => %i[gem_delivery licensing_page],
    "tasks/license_audit.rb" => %i[parity gem_delivery licensing_page],
    "tasks/license_audit/notices.rb" => %i[parity gem_delivery licensing_page],
    "Gemfile" => %i[parity gem_delivery from_delivery licensing_page],
    "README.rdoc" => %i[parity gem_delivery from_delivery licensing_page],
    "Rakefile" => %i[licensing_page],
    "tasks/test_tiers.rb" => %i[licensing_page],
    "test/test_helper.rb" => %i[licensing_page],
    "test/fixtures/cacert-jdx.pem" => %i[licensing_page],
    "tasks/runtime_builder/windows.rb" => %i[parity gem_delivery from_delivery licensing_page],
    "tasks/runtime_builder/recipe.rb" => %i[parity gem_delivery from_delivery licensing_page],
    ".github/workflows/ci.yml" => %i[from_delivery],
    "mise.toml" => %i[parity],
    ".github/scripts/prepare-from.sh" => %i[from_delivery],
    ".github/scripts/deliver-from.sh" => %i[from_delivery],
    "test/fixtures/from/game/fledge.kdl" => %i[from_delivery],
    "runtime/audited.yml" => %i[licensing_page],
    "docs/reference/licensing.md" => %i[licensing_page],
    "tasks/licensing_page.rb" => %i[licensing_page],
    "tasks/runtime_proof.rb" => %i[parity gem_delivery from_delivery licensing_page],
  }.freeze

  def test_a_change_selects_the_checks_that_read_it
    CHECKS_BY_FILE.each do |file, checks|
      assert_equal checks.sort, proof([file]).checks.sort, file
    end
  end

  # What the licensing page's test loads and reads, found from the code
  # and not from the globs: a file the test requires, directly or through
  # what it requires, is one a change to which can break it, and the proof
  # has to run it. The test loads Fledge, and runs through rake.
  def test_every_file_the_licensing_pages_test_loads_selects_the_licensing_page
    loaded = %w[test/integration/licensing_page_test.rb lib/fledge.rb Rakefile].flat_map { |file| loaded_by(file) }.uniq
    loaded += Dir.glob("tasks/*.rake", base: ROOT).flat_map { |file| loaded_by(file) }

    assert_operator loaded.size, :>=, 60
    loaded.uniq.each { |file| assert_includes proof([file]).checks, :licensing_page, file }
  end

  def test_every_ca_bundle_the_licensing_pages_test_reads_selects_the_licensing_page
    bundles = File.read(File.join(ROOT, "test", "support", "ca_bundles.rb")).scan(/"(cacert-[\w-]+\.pem)"/).flatten

    assert_equal 2, bundles.size
    bundles.each { |bundle| assert_includes proof(["test/fixtures/#{bundle}"]).checks, :licensing_page, bundle }
  end

  def test_a_change_selects_the_checks_of_each_of_its_files
    assert_equal %i[from_delivery licensing_page], proof(%w[docs/reference/licensing.md .github/scripts/deliver-from.sh]).checks.sort
  end

  # A change to the records the licensing page is made from reaches no
  # app: the proof builds the runtime, delivers hello, and runs the page's
  # test.
  def test_a_change_to_the_audited_records_alone_runs_the_smoke_tier_and_the_licensing_page
    proof = proof(%w[runtime/audited.yml docs/reference/licensing.md])
    proof.call

    assert_equal [*SMOKE, "the licensing page's test"], proof.steps
  end

  # The audit writes the notices and SBOM that Delivery reads from the
  # app, so a change to its records runs Delivery too.
  def test_a_change_to_the_license_records_runs_delivery_of_the_gem_shaped_app_and_the_licensing_page
    proof = proof(%w[runtime/licenses.yml])
    proof.call

    assert_equal [
      *SMOKE,
      "fledge build parity-bundle",
      "fledge build my_cool_app",
      "bundle install for my_cool_app",
      "deliver.sh MyCoolApp",
      "the licensing page's test",
], proof.steps
  end

  # The runtime builder that parity loads loads the audit.
  def test_a_change_to_the_license_audits_code_runs_parity_too
    assert_equal %i[parity gem_delivery licensing_page], proof(%w[tasks/license_audit/notices.rb]).checks
  end

  # CI's jobs pass no files, and a proof that does not know them cannot
  # leave a check out, so each runs every check.
  def test_files_not_known_run_every_check
    every = %i[parity gem_delivery from_delivery licensing_page]

    assert_equal every, proof(nil).checks
    assert_equal every, proof([]).checks
    proof = proof(nil)
    proof.call

    assert_equal [
      *SMOKE,
      "rake parity",
      "fledge build parity-bundle",
      "fledge build my_cool_app",
      "bundle install for my_cool_app",
      "deliver.sh MyCoolApp",
      "prepare-from.sh",
      "deliver-from.sh",
      "the licensing page's test",
], proof.steps
  end

  # Windows runtimes have no Delivery here: deliver.ps1 has run only on CI's
  # Windows runners.
  def test_a_windows_proof_delivers_nothing
    proof = proof(nil, platform: "x64-mingw-ucrt", runtimes: runtimes_holding("x64-mingw-ucrt"))
    proof.call

    assert_equal ["rake parity", "the licensing page's test"], proof.steps
  end

  # Answers the downloads and unpackers of the runtime builder, which
  # unpacks the proof's llvm-mingw, with no network and no archive: it
  # records each command it is asked to run, and lays out the folder a
  # 7-Zip unpacking of llvm-mingw's Windows zip file makes.
  class UnpackingBuilder
    attr_reader :ran, :sources, :host

    def initialize(host)
      @host = Fledge::Platform.find(host)
      @sources = YAML.safe_load_file(File.join(ROOT, "runtime", "sources.yml"))
      @ran = []
    end

    def fetch(url, _sha256) = File.basename(url)
    def which(*tools) = tools.first

    def run(*command, **)
      @ran << command
      into = command.find { |argument| argument.start_with?("-o") }
      FileUtils.mkdir_p(File.join(into.delete_prefix("-o"), "llvm-mingw-ucrt-x86_64", "bin")) if into
    end
  end

  # Runs the licensing page's check with its steps recorded, each with
  # the env it was given.
  class Licensing < RuntimeProof
    attr_reader :steps

    def initialize(builder:, **)
      super(**)
      @steps = []
      @builder = builder
    end

    def licensing = licensing_page

    private def runtime_builder = @builder

    private def step(label, env, *)
      @steps << [label, env]
    end
  end

  # llvm-mingw's Windows release is a zip file, which the tar of Windows
  # (the GNU tar that Git for Windows and MSYS2 put on PATH) reads as a
  # compressed tarball and fails on: "tar (child): Cannot connect to C:
  # resolve failed", then "xz: File format not recognized". The runtime
  # builder reads it as it does for a Windows runtime's build.
  def test_the_licensing_page_reads_llvm_mingws_windows_zip_file_with_a_zip_reader
    Dir.mktmpdir do |dir|
      builder = UnpackingBuilder.new("x64-mingw-ucrt")
      proof = Licensing.new(builder:, platform: "x64-mingw-ucrt", runtimes: nil, work: dir, out: StringIO.new)
      proof.licensing

      assert_equal ["the licensing page's test"], proof.steps.map(&:first)
      assert_equal File.join(dir, "llvm-mingw", "bin"), proof.steps.first.last.fetch("FLEDGE_LLVM")
      assert_equal %w[7zz], builder.ran.map(&:first)
      assert_equal File.basename(builder.sources.dig("llvm-mingw", "hosts", "x64-mingw-ucrt", "url")), builder.ran.first.last
      assert_equal ".zip", File.extname(builder.ran.first.last)
    end
  end

  # A folder that holds the runtime of +platform+, as one FLEDGE_RUNTIME_DIR
  # can be set to.
  def runtimes_holding(platform)
    Dir.mktmpdir.tap { |folder| FileUtils.touch(File.join(folder, Fledge::Runtimes.file_name(platform))) }
  end

  # Where no runtime builds, a proof with no runtime named would run no
  # check on the platform at all, and pass.
  def test_a_proof_that_can_neither_build_nor_find_a_runtime_fails_saying_what_it_needs
    %w[x64-mingw-ucrt aarch64-mingw-ucrt x86_64-linux-musl].each do |platform|
      [nil, ""].each do |unset|
        error = assert_raises(RuntimeProof::Failed) { proof(%w[CHANGELOG.md], platform:, runtimes: unset).call }

        assert_includes error.message, "the runtime proof needs a runtime for #{platform}", platform
        assert_includes error.message, "FLEDGE_RUNTIME_DIR", platform
      end
    end
  end

  def test_a_proof_whose_runtime_folder_holds_no_runtime_of_the_platform_fails_saying_so
    empty = Dir.mktmpdir
    error = assert_raises(RuntimeProof::Failed) { proof(%w[CHANGELOG.md], platform: "x64-mingw-ucrt", runtimes: empty).call }

    assert_includes error.message, "the runtime proof needs a runtime for x64-mingw-ucrt"
    assert_includes error.message, "#{empty} holds no #{Fledge::Runtimes.file_name('x64-mingw-ucrt')}"
  end

  # The Android runtime's build packs its AAR with Gradle, which needs the
  # SDK that bin/android-sdk lays out, as "Android on Linux" in
  # CONTRIBUTING.md runs it first; after the build, the proof failed on a
  # clean checkout with "SDK location not found".
  def test_the_android_proof_lays_out_the_sdk_before_it_builds_a_runtime
    previous = ENV.fetch("MISE_ENV", nil)
    ENV["MISE_ENV"] = "android"
    proof = Recording.new(platform: "android", runtimes: nil, work: Dir.mktmpdir, out: StringIO.new)
    proof.call

    assert_equal "the Android SDK", proof.steps.first
    assert_includes proof.steps, "the android runtime"
  ensure
    ENV["MISE_ENV"] = previous
  end
end
