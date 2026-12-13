# frozen_string_literal: true

require_relative "test_helper"
require "digest"
require "socket"
require "stringio"
require_relative "support/loopback_server"
require_relative "../tasks/download_cache"

# A pin's mirrors, tried in order after its URL, each download checked
# against the one SHA-256 the pin names.
class DownloadCacheTest < Minitest::Test
  BODY = ("musl source " * 1_000).freeze
  SHA = Digest::SHA256.hexdigest(BODY)

  def setup
    @server = LoopbackServer.new({
      "/primary/musl-1.2.5.tar.gz" => [503, {}, "down"],
      "/other/musl-1.2.5.tar.gz" => [200, {}, "#{BODY}, changed"],
      "/mirror/musl_1.2.5.orig.tar.gz" => [200, {}, BODY],
    })
    # A server that hangs up on every connection, so that a download from
    # it fails at once. A port that nothing listens on fails too, but
    # Windows takes two seconds to give up on each try of one.
    @hang_up = TCPServer.new("127.0.0.1", 0)
    @hanging_up = Thread.new { loop { @hang_up.accept.close } }
    @dead = "http://127.0.0.1:#{@hang_up.addr[1]}/musl-1.2.5.tar.gz"
  end

  def teardown
    @server.stop
    @hanging_up.kill
    @hang_up.close
  end

  def cache(dir, **)
    @waits = []
    DownloadCache.new(dir, sleeper: @waits.method(:push), **)
  end

  def quietly(&)
    $stdout = StringIO.new
    yield
  ensure
    $stdout = STDOUT
  end

  # The files under +dir+, but folders and the empty lock files
  # Outfit::Download.save keeps.
  def saved(dir)
    Dir.glob("**/*", base: dir).reject { |name| name.end_with?(".lock") || File.directory?(File.join(dir, name)) }
  end

  # Each file is kept under its SHA-256, so two pins of one name, such
  # as two builds of one file name, never take each other's
  # place while a build reads one.
  def test_two_pins_of_one_file_name_are_kept_apart
    other = "#{BODY}, changed"
    server = LoopbackServer.new({ "/a/musl.tar.gz" => [200, {}, BODY], "/b/musl.tar.gz" => [200, {}, other] })
    Dir.mktmpdir do |dir|
      first = quietly { cache(dir).fetch(server.url("/a/musl.tar.gz"), SHA) }
      second = quietly { cache(dir).fetch(server.url("/b/musl.tar.gz"), Digest::SHA256.hexdigest(other)) }

      assert_equal [BODY, other], [File.read(first), File.read(second)]
      assert_equal [File.join(dir, SHA, "musl.tar.gz"), File.join(dir, Digest::SHA256.hexdigest(other), "musl.tar.gz")], [first, second]
    end
  ensure
    server&.stop
  end

  # Writes +body+ as +name+ in the folder of its SHA-256 under +dir+, as
  # #fetch keeps a download, and returns that SHA-256.
  def keep(dir, name, body)
    sha = Digest::SHA256.hexdigest(body)
    FileUtils.mkdir_p(File.join(dir, sha))
    File.write(File.join(dir, sha, name), body)
    sha
  end

  # A file no URL serves, such as Ruby's source made by an earlier job of
  # the same run, goes where #fetch keeps its URL's download, and #fetch
  # then downloads nothing: @dead answers no one.
  def test_a_file_added_is_the_one_its_url_fetches
    Dir.mktmpdir do |dir|
      file = File.join(dir, "made.tar.gz")
      File.write(file, BODY)
      cache = File.join(dir, "cache")

      added = cache(cache).add(file, @dead, SHA)

      assert_equal File.join(cache, SHA, "musl-1.2.5.tar.gz"), added
      assert_equal added, quietly { cache(cache).fetch(@dead, SHA) }
      assert_equal BODY, File.read(added)
    end
  end

  def test_a_file_whose_sha256_is_not_the_one_given_is_not_added
    Dir.mktmpdir do |dir|
      file = File.join(dir, "made.tar.gz")
      File.write(file, "#{BODY}, changed")
      cache = File.join(dir, "cache")

      error = assert_raises(Outfit::Error) { cache(cache).add(file, @dead, SHA) }
      assert_match(/made\.tar\.gz has the SHA-256 \h{64}, not #{SHA}/, error.message)
      refute Dir.exist?(cache)
    end
  end

  # CI restores a set an earlier run saved; what no pin names any more
  # goes before the set is saved again, so it does not grow with every
  # pin that ever changed.
  def test_prune_removes_what_no_pin_names_and_keeps_the_rest
    Dir.mktmpdir do |dir|
      kept = keep(dir, "ruby.tar.gz", "ruby")
      gone = keep(dir, "old-ruby.tar.gz", "old ruby")
      File.write(File.join(dir, "stray.txt"), "stray")

      DownloadCache.new(dir).prune([kept.upcase, "f" * 64])

      assert_equal ["#{kept}/ruby.tar.gz"], saved(dir)
      refute_path_exists File.join(dir, gone)
    end
  end

  def test_prune_of_a_folder_that_is_not_there_does_nothing
    Dir.mktmpdir do |dir|
      DownloadCache.new(File.join(dir, "none")).prune(["f" * 64])

      refute_path_exists File.join(dir, "none")
    end
  end

  # CI keys the saved set by what it holds, so two runs that hold the
  # same files share one entry, and any other file makes another.
  def test_the_digest_names_exactly_the_files_kept
    Dir.mktmpdir do |one|
      Dir.mktmpdir do |two|
        keep(one, "a.tar.gz", "a")
        keep(one, "b.tar.gz", "b")
        keep(two, "b.tar.gz", "b")
        keep(two, "a.tar.gz", "a")
        File.write(File.join(two, Digest::SHA256.hexdigest("a"), "a.tar.gz.lock"), "")
        File.write(File.join(two, Digest::SHA256.hexdigest("b"), "b.tar.gz.part"), "half")

        assert_equal DownloadCache.new(one).digest, DownloadCache.new(two).digest
        assert_match(/\A\h{64}\z/, DownloadCache.new(one).digest)

        keep(two, "c.tar.gz", "c")

        refute_equal DownloadCache.new(one).digest, DownloadCache.new(two).digest
      end
    end
  end

  def test_the_digest_changes_with_a_files_name_under_the_same_sha256
    Dir.mktmpdir do |one|
      Dir.mktmpdir do |two|
        keep(one, "a.tar.gz", "a")
        keep(two, "a.tgz", "a")

        refute_equal DownloadCache.new(one).digest, DownloadCache.new(two).digest
      end
    end
  end

  def test_an_empty_or_missing_folder_has_no_digest
    Dir.mktmpdir do |dir|
      assert_nil DownloadCache.new(dir).digest
      assert_nil DownloadCache.new(File.join(dir, "none")).digest
    end
  end

  # Every build on a computer shares one cache, in the user's cache folder.
  def test_the_cache_is_outfits_folder_in_the_users_cache_folder
    assert_equal File.expand_path("/var/cache/me/outfit/downloads"), DownloadCache.folder({ "XDG_CACHE_HOME" => "/var/cache/me" })
    assert_equal File.expand_path("/home/me/.cache/outfit/downloads"), DownloadCache.folder({ "HOME" => "/home/me" })
  end

  def test_a_mirror_serves_the_file_when_the_url_cannot_and_keeps_the_urls_file_name
    Dir.mktmpdir do |dir|
      path = quietly { cache(dir).fetch(@dead, SHA, mirrors: [@server.url("/mirror/musl_1.2.5.orig.tar.gz")]) }

      assert_equal File.join(dir, SHA, "musl-1.2.5.tar.gz"), path
      assert_equal BODY, File.read(path)
      assert_equal ["#{SHA}/musl-1.2.5.tar.gz"], saved(dir)
    end
  end

  def test_a_mirror_serving_other_bytes_is_rejected_and_the_next_one_tried
    mirrors = [@server.url("/other/musl-1.2.5.tar.gz"), @server.url("/mirror/musl_1.2.5.orig.tar.gz")]
    Dir.mktmpdir do |dir|
      path = quietly { cache(dir).fetch(@server.url("/primary/musl-1.2.5.tar.gz"), SHA, mirrors:) }

      assert_equal BODY, File.read(path)
      assert_equal [*%w[/primary/musl-1.2.5.tar.gz] * 5, "/other/musl-1.2.5.tar.gz", "/mirror/musl_1.2.5.orig.tar.gz"], @server.requests
    end
  end

  def test_the_url_comes_first_and_its_mirrors_are_not_asked_when_it_answers
    mirror = LoopbackServer.new({ "/musl-1.2.5.tar.gz" => [200, {}, BODY] })
    Dir.mktmpdir do |dir|
      quietly { cache(dir).fetch(mirror.url("/musl-1.2.5.tar.gz"), SHA, mirrors: [@server.url("/mirror/musl_1.2.5.orig.tar.gz")]) }

      assert_empty @server.requests
    end
  ensure
    mirror&.stop
  end

  def test_when_every_url_fails_the_error_names_each_one_and_why
    primary = @server.url("/primary/musl-1.2.5.tar.gz")
    other = @server.url("/other/musl-1.2.5.tar.gz")
    Dir.mktmpdir do |dir|
      error = assert_raises(Outfit::Error) { quietly { cache(dir).fetch(primary, SHA, mirrors: [other, @dead]) } }

      lines = error.message.lines(chomp: true)
      assert_equal "could not download musl-1.2.5.tar.gz from any of its 3 URLs:", lines[0]
      assert_equal "  could not download #{primary}: 503 X", lines[1]
      assert_match(/\A  #{Regexp.escape(other)} has SHA-256 \h{64}, but #{SHA} was expected\./, lines[2])
      assert_match(/\A  could not download #{Regexp.escape(@dead)}: /, lines[3])
      assert_equal 4, lines.size
      assert_empty saved(dir)
    end
  end

  def test_a_pin_without_mirrors_fails_with_its_one_error
    Dir.mktmpdir do |dir|
      error = assert_raises(Outfit::Error) { quietly { cache(dir).fetch(@server.url("/primary/musl-1.2.5.tar.gz"), SHA) } }

      assert_equal "could not download #{@server.url('/primary/musl-1.2.5.tar.gz')}: 503 X", error.message
    end
  end

  def test_a_cached_file_is_used_without_downloading
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, SHA))
      File.write(File.join(dir, SHA, "musl-1.2.5.tar.gz"), BODY)

      assert_equal File.join(dir, SHA, "musl-1.2.5.tar.gz"), cache(dir).fetch(@dead, SHA, mirrors: [@dead])
    end
  end

  def test_a_server_that_answers_504_a_few_times_is_asked_again_with_growing_waits
    answers = [[504, {}, "Gateway Time-out"], [504, {}, ""], [200, {}, BODY]]
    server = LoopbackServer.new({ "/musl.tar.gz" => -> { answers.shift } })
    Dir.mktmpdir do |dir|
      path = quietly { cache(dir).fetch(server.url("/musl.tar.gz"), SHA) }

      assert_equal BODY, File.read(path)
      assert_equal %w[/musl.tar.gz] * 3, server.requests
      assert_equal [5, 10], @waits
    end
  ensure
    server&.stop
  end

  def test_the_retries_are_bounded_and_the_waits_stop_growing_at_a_minute
    server = LoopbackServer.new({ "/musl.tar.gz" => [503, {}, "down"] })
    Dir.mktmpdir do |dir|
      error = assert_raises(Outfit::Error) { quietly { cache(dir, tries: 8).fetch(server.url("/musl.tar.gz"), SHA) } }

      assert_equal "could not download #{server.url('/musl.tar.gz')}: 503 X", error.message
      assert_equal 8, server.requests.size
      assert_equal [5, 10, 20, 40, 60, 60, 60], @waits
    end
  ensure
    server&.stop
  end

  def test_429_and_408_are_retried
    [429, 408].each do |status|
      answers = [[status, {}, ""], [200, {}, BODY]]
      server = LoopbackServer.new({ "/f" => -> { answers.shift } })
      Dir.mktmpdir { |dir| quietly { cache(dir).fetch(server.url("/f"), SHA) } }

      assert_equal 2, server.requests.size, "status #{status}"
      server.stop
    end
  end

  def test_a_connection_that_fails_is_retried
    Dir.mktmpdir do |dir|
      assert_raises(Outfit::Error) { quietly { cache(dir, tries: 3).fetch(@dead, SHA) } }

      assert_equal [5, 10], @waits
    end
  end

  def test_a_wrong_body_is_not_retried
    server = LoopbackServer.new({ "/f" => [200, {}, "#{BODY}, changed"] })
    Dir.mktmpdir do |dir|
      error = assert_raises(Outfit::Error) { quietly { cache(dir).fetch(server.url("/f"), SHA) } }

      assert_match(/has SHA-256 \h{64}, but #{SHA} was expected/, error.message)
      assert_equal ["/f"], server.requests
      assert_empty @waits
      assert_empty saved(dir)
    end
  ensure
    server&.stop
  end

  # Standard output that counts its flushes.
  class Flushed < StringIO
    attr_reader :flushes

    def flush
      @flushes = @flushes.to_i + 1
      super
    end
  end

  # A build's log is a pipe, where Ruby holds standard output back until
  # its buffer fills, so a download's lines are flushed as they are
  # written, and a long one says how far it got.
  def test_a_slow_download_reports_its_progress_on_standard_output_at_once
    slowly = -> (client) { BODY.each_char.each_slice(2_000) { |bytes| client.write(bytes.join) && sleep(0.05) } }
    server = LoopbackServer.new({ "/musl.tar.gz" => [200, { "Content-Length" => BODY.bytesize.to_s }, slowly] })
    out = Flushed.new
    $stdout = out
    Dir.mktmpdir do |dir|
      cache(dir, pace: Outfit::Download::Pace.new(bytes: 1, seconds: 5, report: 0.1)).fetch(server.url("/musl.tar.gz"), SHA)
    end
    lines = out.string.lines(chomp: true)

    assert_equal "Downloading #{server.url('/musl.tar.gz')}", lines.first
    assert_match(%r{\Amusl\.tar\.gz: \d+\.\d MB of 0\.0 MB \(\d+%\), \d+\.\d MB/s\z}, lines[1])
    assert_equal lines.size, out.flushes
  ensure
    $stdout = STDOUT
    server&.stop
  end

  def test_a_4xx_is_not_retried
    server = LoopbackServer.new({ "/gone" => [404, {}, ""], "/denied" => [403, {}, ""], "/bad" => [400, {}, ""] })
    Dir.mktmpdir do |dir|
      %w[/gone /denied /bad].each do |path|
        assert_raises(Outfit::Error) { quietly { cache(dir).fetch(server.url(path), SHA) } }
      end

      assert_equal %w[/gone /denied /bad], server.requests
      assert_empty @waits
    end
  ensure
    server&.stop
  end
end
