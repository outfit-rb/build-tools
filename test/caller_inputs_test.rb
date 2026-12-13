# frozen_string_literal: true

require "open3"
require_relative "test_helper"

# .github/scripts/caller-inputs.sh, which rubies.yml runs to put the pins
# and the patches that a calling repository declares in place of this
# repository's own: run as a job runs it, from the root of a copy of this
# repository, against a calling repository's checkout, with patches
# served from a repository on this computer instead of outfit-rb/patches.
class CallerInputsTest < Minitest::Test
  parallelize_me!

  SCRIPT = File.expand_path("../.github/scripts/caller-inputs.sh", __dir__)

  # What the caller's pins hold, and what this repository's own hold.
  CALLERS = { "sources.yml" => "caller sources\n", "licenses.yml" => "caller licenses\n", "notices/ruby/NOTICE" => "caller notice\n" }.freeze
  OWN = { "sources.yml" => "own sources\n", "licenses.yml" => "own licenses\n", "notices/stale/NOTICE" => "own notice\n" }.freeze

  # What the tests share, made once because git is the slow part: the
  # repository that serves patches, the calling repository (which the
  # script only reads), and a template of this repository's inputs/ and
  # patches submodule, which each test copies, since the script changes
  # them.
  module Fixture
    # The caller's folders, by path: the pins it declares, and pins that
    # lack one of the three files.
    PINS = {
      "pins" => CALLERS,
      "ci/pins" => CALLERS,
      "pins..old" => CALLERS,
      "without-sources.yml" => CALLERS.except("sources.yml"),
      "without-licenses.yml" => CALLERS.except("licenses.yml"),
      "without-notices" => CALLERS.slice("sources.yml", "licenses.yml"),
    }.freeze

    Made = Data.define(:root, :own_patches, :callers_patches)

    # Tests on several threads ask for what they share at once: one makes
    # it, and the others wait for it.
    MAKING = Mutex.new

    def self.made
      MAKING.synchronize { @made ||= build.tap { |made| Minitest.after_run { FileUtils.rm_rf(made.root) } } }
    end

    def self.build
      root = Dir.mktmpdir("caller-inputs")
      origin = File.join(root, "patches-origin")
      own = commit(origin, "own series\n")
      git(root, "clone", "--quiet", origin, File.join(root, "template", "patches"))
      callers = commit(origin, "caller series\n")
      # The caller's commit is not the tip of patches, as one of an older
      # series need not be.
      commit(origin, "newer series\n")
      OWN.each { |path, text| write(File.join(root, "template", "inputs", path), text) }
      calling(File.join(root, "caller"), callers)
      Made.new(root:, own_patches: own, callers_patches: callers)
    end

    # The calling repository at +folder+: its pins, and a submodule of
    # patches at +patches+.
    def self.calling(folder, patches)
      PINS.each { |name, files| files.each { |path, text| write(File.join(folder, name, path), text) } }
      git(folder, "init", "--quiet")
      git(folder, "add", ".")
      git(folder, "update-index", "--add", "--cacheinfo", "160000,#{patches},patches")
      git(folder, "commit", "--quiet", "-m", "chore: declare")
    end

    # A commit that sets patches' series in the repository at +folder+;
    # returns its SHA.
    def self.commit(folder, series)
      FileUtils.mkdir_p(folder)
      git(folder, "init", "--quiet") unless File.directory?(File.join(folder, ".git"))
      write(File.join(folder, "series"), series)
      git(folder, "add", ".")
      git(folder, "commit", "--quiet", "-m", "chore: a series")
      Open3.capture2("git", "-C", folder, "rev-parse", "HEAD").first.chomp
    end

    def self.git(folder, *)
      system("git", "-C", folder, "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", *, exception: true)
    end

    def self.write(path, text)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, text)
    end
  end

  def setup
    made = Fixture.made
    @own_patches = made.own_patches
    @callers_patches = made.callers_patches
    @caller = File.join(made.root, "caller")
    @tools = Dir.mktmpdir("tools", made.root)
    FileUtils.cp_r(File.join(made.root, "template", "."), @tools)
  end

  def teardown
    FileUtils.rm_rf(@tools)
  end

  def test_the_callers_pins_take_the_place_of_inputs
    out, err, status = declare("pins", "")

    assert_predicate status, :success?, err
    assert_equal CALLERS, inputs
    assert_includes out, "Building from the pins, license map, and notices of the calling repository's pins"
  end

  def test_pins_in_a_folder_of_the_caller_are_found
    _, err, status = declare("ci/pins", "")

    assert_predicate status, :success?, err
    assert_equal CALLERS, inputs
  end

  def test_an_empty_pins_and_patches_keep_those_of_this_repository
    _, err, status = declare("", "")

    assert_predicate status, :success?, err
    assert_equal [OWN, @own_patches], [inputs, patches_commit]
  end

  %w[sources.yml licenses.yml notices].each do |missing|
    define_method(:"test_pins_without_#{missing.tr('.', '_')}_fail_before_anything_is_replaced") do
      _, err, status = declare("without-#{missing}", "")

      assert_equal 1, status.exitstatus
      assert_includes err, "caller-inputs.sh: the calling repository's without-#{missing} has no #{missing}"
      assert_equal OWN, inputs
    end
  end

  # A caller's notices are the whole of its license texts, so one of this
  # repository's that the caller has no use for must not stay.
  def test_the_callers_notices_replace_those_of_this_repository
    declare("pins", "")

    refute_path_exists File.join(@tools, "inputs", "notices", "stale")
  end

  def test_the_patches_submodule_moves_to_the_callers_commit_which_is_fetched
    out, err, status = declare("", "patches")

    assert_predicate status, :success?, out + err
    assert_equal [OWN, @callers_patches], [inputs, patches_commit]
    assert_includes err, "Fetching outfit-rb/patches at #{@callers_patches}, the calling repository's patches, into patches"
  end

  def test_a_submodule_named_with_a_trailing_slash_is_found
    _, err, status = declare("", "patches/")

    assert_predicate status, :success?, err
    assert_equal @callers_patches, patches_commit
    assert_includes err, "the calling repository's patches, into patches\n"
  end

  def test_pins_and_patches_are_both_taken_in_one_call
    _, err, status = declare("pins", "patches")

    assert_predicate status, :success?, err
    assert_equal [CALLERS, @callers_patches], [inputs, patches_commit]
  end

  # A folder of the caller's tree, and a path it lacks, are no submodule.
  def test_a_patches_path_that_is_no_submodule_fails
    ["pins", "nowhere"].each do |path|
      _, err, status = declare("", path)

      assert_equal 1, status.exitstatus
      assert_includes err, "caller-inputs.sh: the calling repository's #{path} is not a submodule"
    end
    assert_equal @own_patches, patches_commit
  end

  # Each path the caller declares has to lead inside its checkout, or a
  # caller could make a build read a file of the runner and ship it.
  OUTSIDE = ["/etc", "/etc/pins", "../pins", "pins/..", "pins/../../pins", "..", "a/../../b", "pins\\x", "\\pins"].freeze

  OUTSIDE.each_with_index do |path, index|
    define_method(:"test_a_pins_path_that_leaves_the_caller_fails_#{index}") do
      assert_refused path, declare(path, "")
    end

    define_method(:"test_a_patches_path_that_leaves_the_caller_fails_#{index}") do
      assert_refused path, declare("", path)
    end
  end

  # Only a path segment that is ".." leaves, never a name that holds dots.
  def test_a_name_that_holds_two_dots_is_a_path_inside_the_caller
    _, err, status = declare("pins..old", "")

    assert_predicate status, :success?, err
    assert_equal CALLERS, inputs
  end

  def test_it_is_called_with_three_arguments
    _, err, status = capture("sh", SCRIPT, @caller, "pins")

    assert_equal 2, status.exitstatus
    assert_includes err, "usage: caller-inputs.sh CALLER PINS PATCHES"
  end

  private def assert_refused(path, result)
    _, err, status = result

    assert_equal 1, status.exitstatus, "#{path} is accepted"
    assert_includes err, "caller-inputs.sh: #{path} is not a path inside the calling repository"
    assert_equal [OWN, @own_patches], [inputs, patches_commit]
  end

  # Runs the script in this repository's stand-in with the caller's
  # checkout, and +pins+ and +patches+ as the workflow gives them.
  private def declare(pins, patches)
    capture("sh", SCRIPT, @caller, pins, patches)
  end

  private def capture(*command)
    Open3.capture3(*command, chdir: @tools)
  end

  # What is in this repository's inputs/, by path.
  private def inputs
    folder = File.join(@tools, "inputs")
    Dir.glob("**/*", base: folder).select { |path| File.file?(File.join(folder, path)) }
      .to_h { |path| [path, File.read(File.join(folder, path))] }
  end

  private def patches_commit
    out, = Open3.capture2("git", "-C", File.join(@tools, "patches"), "rev-parse", "HEAD")
    out.chomp
  end
end
