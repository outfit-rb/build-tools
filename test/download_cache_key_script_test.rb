# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/task_script"
require_relative "../tasks/download_cache"

# `ruby .github/scripts/download_cache_key.rb`, which a job of rubies.yml
# runs after its downloads, to key the saved downloads by the files they
# are.
class DownloadCacheKeyScriptTest < Minitest::Test
  parallelize_me!

  # The SHA-256 of one pin in inputs/sources.yml, and of one in
  # inputs/phones.yml, which the script keeps the downloads of.
  SOURCES_PIN = File.read(File.join(TaskScript::ROOT, "inputs", "sources.yml"))[/\b\h{64}\b/]
  PHONES_PIN = File.read(File.join(TaskScript::ROOT, "inputs", "phones.yml"))[/\b\h{64}\b/]
  UNPINNED = "0" * 64

  def setup
    @work = Dir.mktmpdir("download-cache-key-script")
    @output = File.join(@work, "github-output")
    @downloads = DownloadCache.folder({ "XDG_CACHE_HOME" => @work })
  end

  def teardown
    FileUtils.rm_rf(@work)
  end

  def test_it_keeps_the_downloads_of_the_pins_and_keys_them_by_their_files
    download(SOURCES_PIN, "ruby.tar.gz")
    download(PHONES_PIN, "runtime.dmg")
    download(UNPINNED, "old.tar.gz")

    out, err, status = run_script

    assert_predicate status, :success?, err
    assert_equal "", out
    assert_equal [PHONES_PIN, SOURCES_PIN].sort, Dir.children(@downloads).sort
    files = ["#{SOURCES_PIN}/ruby.tar.gz", "#{PHONES_PIN}/runtime.dmg"].sort

    assert_equal "files=#{Digest::SHA256.hexdigest(files.map { |file| "#{file}\n" }.join)}\n", File.read(@output)
  end

  def test_it_gives_an_empty_key_for_a_folder_with_no_pinned_download
    download(UNPINNED, "old.tar.gz")

    _out, err, status = run_script

    assert_predicate status, :success?, err
    assert_empty Dir.children(@downloads)
    assert_equal "files=\n", File.read(@output)
  end

  def test_it_adds_to_the_file_that_holds_the_job_s_other_outputs
    File.write(@output, "cache-hit=true\n")

    run_script

    assert_equal "cache-hit=true\nfiles=\n", File.read(@output)
  end

  def test_it_refuses_to_prune_anywhere_but_a_github_actions_job
    download(UNPINNED, "old.tar.gz")

    out, err, status = run_script(env: { "GITHUB_ACTIONS" => nil })

    assert_equal 1, status.exitstatus
    assert_equal "", out
    assert_equal "download_cache_key: only for a GitHub Actions job, which sets GITHUB_ACTIONS and GITHUB_OUTPUT\n", err
    assert_path_exists(File.join(@downloads, UNPINNED, "old.tar.gz"))
  end

  def test_it_refuses_a_job_that_has_nowhere_to_write_its_output
    _out, err, status = run_script(env: { "GITHUB_OUTPUT" => nil })

    assert_equal 1, status.exitstatus
    assert_includes err, "only for a GitHub Actions job"
  end

  private def download(sha256, name)
    FileUtils.mkdir_p(File.join(@downloads, sha256))
    File.write(File.join(@downloads, sha256, name), sha256)
  end

  private def run_script(env: {})
    TaskScript.run("download_cache_key.rb", folder: ".github/scripts",
      env: { "XDG_CACHE_HOME" => @work, "GITHUB_ACTIONS" => "true", "GITHUB_OUTPUT" => @output }.merge(env))
  end
end
