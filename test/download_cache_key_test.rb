# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/download_cache_key"

# What a job of rubies.yml does to the download cache before it saves
# it: the files of unpinned downloads go, and the files left key the
# saved set.
class DownloadCacheKeyTest < Minitest::Test
  PINNED = "a" * 64
  PHONE = "b" * 64
  UNPINNED = "c" * 64

  def setup
    @work = Dir.mktmpdir("download-cache-key")
    @inputs = File.join(@work, "inputs")
    FileUtils.mkdir_p(@inputs)
    File.write(File.join(@inputs, "sources.yml"), "ruby:\n  sha256: #{PINNED}\n")
    File.write(File.join(@inputs, "phones.yml"), "ios:\n  sha256: #{PHONE.upcase}\n")
    @downloads = File.join(@work, "downloads")
    @output = File.join(@work, "github-output")
    @env = { "GITHUB_ACTIONS" => "true", "GITHUB_OUTPUT" => @output }
  end

  def teardown
    FileUtils.rm_rf(@work)
  end

  def test_it_removes_the_downloads_no_pin_names_and_keys_the_rest_by_their_files
    download(PINNED, "ruby.tar.gz")
    download(PHONE, "runtime.dmg")
    download(UNPINNED, "old.tar.gz")

    key.call

    assert_equal [PINNED, PHONE], Dir.children(@downloads).sort
    assert_equal "files=#{Digest::SHA256.hexdigest("#{PINNED}/ruby.tar.gz\n#{PHONE}/runtime.dmg\n")}\n", File.read(@output)
  end

  def test_it_keys_a_folder_that_holds_nothing_by_nothing
    key.call

    assert_equal "files=\n", File.read(@output)
  end

  def test_it_writes_after_the_outputs_the_job_already_has
    File.write(@output, "cache-hit=true\n")

    key.call

    assert_equal "cache-hit=true\nfiles=\n", File.read(@output)
  end

  def test_it_does_not_touch_a_folder_outside_a_github_actions_job
    download(UNPINNED, "old.tar.gz")

    refused(@env.merge("GITHUB_ACTIONS" => "false"))

    assert_path_exists(File.join(@downloads, UNPINNED, "old.tar.gz"))
    refute_path_exists(@output)
  end

  def test_it_refuses_a_job_that_names_no_file_for_its_outputs
    download(UNPINNED, "old.tar.gz")

    refused(@env.except("GITHUB_OUTPUT"))

    assert_path_exists(File.join(@downloads, UNPINNED, "old.tar.gz"))
  end

  def test_it_looks_for_the_cache_where_the_builds_keep_it
    cache = DownloadCache.folder({ "XDG_CACHE_HOME" => @work })
    FileUtils.mkdir_p(File.join(cache, UNPINNED))

    DownloadCacheKey.new(env: @env.merge("XDG_CACHE_HOME" => @work), root: @work).call

    assert_empty Dir.children(cache)
  end

  private def key
    DownloadCacheKey.new(env: @env, root: @work, cache: DownloadCache.new(@downloads))
  end

  private def download(sha256, name)
    FileUtils.mkdir_p(File.join(@downloads, sha256))
    File.write(File.join(@downloads, sha256, name), sha256)
  end

  private def refused(env)
    error = assert_raises(SystemExit) do
      capture_io { DownloadCacheKey.new(env:, root: @work, cache: DownloadCache.new(@downloads)).call }
    end

    refute_predicate error, :success?
    assert_equal DownloadCacheKey::REFUSAL, error.message
  end
end
