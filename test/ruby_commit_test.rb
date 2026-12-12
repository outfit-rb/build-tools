# frozen_string_literal: true

require "open3"
require_relative "test_helper"
require_relative "support/loopback_server"
require_relative "../tasks/ruby_commit"

# A record of a commit of Ruby's master names everything Ruby's source is
# made from at that commit, and the checkout made from it holds only what
# the record pins, each checked before anything reads it.
class RubyCommitTest < Minitest::Test
  IMAGE = "docker.io/library/ruby:4.1.0-preview1-trixie@sha256:#{'f' * 64}".freeze
  GEM = "minitest-6.1.0.gem"
  GEM_BYTES = "a gem's bytes"

  # Ruby's repository, as one commit of the files a record reads, made
  # once for every test, since git takes a tenth of a second or more for
  # each command on some systems: its path, the commit, and the SHA-256 of
  # git archive's tar of it.
  def self.upstream
    @upstream ||= begin
      folder = Dir.mktmpdir
      Minitest.after_run { FileUtils.rm_rf(folder) }
      files = { "version.h" => "#define RUBY_VERSION_TEENY 0\n", "gems/bundled_gems" => "minitest 6.1.0 https://github.com/minitest/minitest\n" }
      revision = Repository.commit(folder, files)
      [folder, revision, Digest::SHA256.hexdigest(Repository.git(folder, "archive", "--format=tar", revision))]
    end
  end

  def setup
    @root = Dir.mktmpdir
    @upstream, @revision, @sha256 = self.class.upstream
    @server = LoopbackServer.new("/downloads/#{GEM}" => [200, {}, GEM_BYTES])
    @rubygems = @server.url("/")
  end

  def teardown
    @server.stop
    FileUtils.rm_rf(@root)
  end

  def record(**changes)
    RubyCommit.new(revision: @revision, date: "2026-12-12", version: "4.1.0-dev", image: IMAGE, sha256: @sha256,
      gems: { GEM => Digest::SHA256.hexdigest(GEM_BYTES) }).with(**changes)
  end

  def test_the_record_reads_back_as_the_commit_it_was_written_from
    assert_equal record, RubyCommit.load(record.dump)
    assert_includes record.dump, "revision: #{@revision}\n"
  end

  def test_a_record_that_lacks_a_field_or_is_no_mapping_fails
    error = assert_raises(RubyCommit::Error) { RubyCommit.load(record.dump.sub(/^image: .*\n/, "")) }
    assert_equal "the record of Ruby's master gives no image", error.message
    assert_raises(RubyCommit::Error) { RubyCommit.load("--- A commit\n") }
    assert_raises(RubyCommit::Error) { RubyCommit.load("--- 2026-12-12\n") }
  end

  # The revision, the image, and each gem's name reach a command line or a
  # path, so a record of another shape fails before anything runs.
  def test_a_record_whose_fields_are_not_of_their_shape_fails
    [
      { revision: @revision[0, 10] },
      { image: "docker.io/library/ruby:4.1.0-preview1-trixie" },
      { sha256: "abc" },
      { gems: {} },
      { gems: { "../minitest-6.1.0.gem" => "a" * 64 } },
      { gems: { GEM => "abc" } },
    ].each do |change|
      assert_raises(RubyCommit::Error, change.inspect) { RubyCommit.load(record(**change).dump) }
    end
  end

  # tool/make-snapshot exports the branch the checkout is on, and stops on
  # one that tracks no upstream; it downloads no gem that gems/ holds.
  def test_prepare_checks_the_commit_out_on_master_with_each_gem
    checkout = quietly { record.prepare(@root, repository: @upstream, rubygems: @rubygems) }

    assert_equal File.join(@root, "ruby"), checkout
    assert_equal @revision, git(checkout, "rev-parse", "HEAD").strip
    assert_equal "origin/master", git(checkout, "rev-parse", "--abbrev-ref", "master@{upstream}").strip
    assert_equal GEM_BYTES, File.read(File.join(checkout, "gems", GEM))
  end

  def test_prepare_checks_out_nothing_whose_files_the_record_does_not_pin
    error = assert_raises(RubyCommit::Error) { quietly { record(sha256: "0" * 64).prepare(@root, repository: @upstream, rubygems: @rubygems) } }

    assert_match(/\ARuby's master at #{@revision} has files whose SHA-256 is \h{64}, not 0{64}, which the record pins\z/o, error.message)
    refute_path_exists File.join(@root, "ruby", "version.h")
    assert_empty @server.requests
  end

  def test_the_command_prepares_the_record_and_fails_on_a_gem_it_does_not_pin
    path = File.join(@root, "ruby-master.yml")
    File.write(path, record.dump)
    out, = capture_io { assert_equal 0, RubyCommit.main(["prepare", path, File.join(@root, "made")], repository: @upstream, rubygems: @rubygems) }
    assert_equal "#{File.join(@root, 'made', 'ruby')}\n", out

    File.write(path, record(gems: { GEM => "0" * 64 }).dump)
    _, err = capture_io { assert_equal 1, RubyCommit.main(["prepare", path, File.join(@root, "again")], repository: @upstream, rubygems: @rubygems) }
    assert_match(/^ruby_commit\.rb: .*minitest-6\.1\.0\.gem has SHA-256 \h{64}, but 0{64} was expected/, err)
    refute_path_exists File.join(@root, "again", "ruby", "gems", GEM)
  end

  def test_the_command_fails_on_a_commit_it_cannot_fetch_or_a_wrong_line
    path = File.join(@root, "ruby-master.yml")
    File.write(path, record(revision: "0" * 40).dump)
    _, err = capture_io { assert_equal 1, RubyCommit.main(["prepare", path, File.join(@root, "made")], repository: @upstream, rubygems: @rubygems) }
    assert_match(/^ruby_commit\.rb: git -c http\.lowSpeedLimit=1000 .* fetch .* failed in /, err)

    _, err = capture_io { assert_equal 2, RubyCommit.main(["prepare", path]) }
    assert_equal "#{RubyCommit::USAGE}\n", err
  end

  # What the block returns, with what it writes kept out of the test's
  # output.
  private def quietly
    result = nil
    capture_io { result = yield }
    result
  end

  private def git(...) = Repository.git(...)

  # The git the tests run, to make a repository and to read a checkout.
  module Repository
    # A commit of +files+, by path, in a new repository at +folder+.
    def self.commit(folder, files)
      git(folder, "init", "--quiet")
      files.each do |path, text|
        FileUtils.mkdir_p(File.dirname(File.join(folder, path)))
        File.binwrite(File.join(folder, path), text)
      end
      git(folder, "add", "--all")
      git(folder, "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "--quiet", "--message", "A commit")
      git(folder, "rev-parse", "HEAD").strip
    end

    # The output of git, run in +folder+ with +arguments+.
    def self.git(folder, *arguments)
      output, status = Open3.capture2("git", *arguments, chdir: folder, binmode: true)
      raise "git #{arguments.join(' ')} failed" unless status.success?

      output
    end
  end
end
