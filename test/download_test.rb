# frozen_string_literal: true

require "openssl"
require "securerandom"
require_relative "test_helper"
require_relative "support/loopback_server"
require "outfit/download"

# How Outfit::Download reads and saves what a URL serves, through
# Net::HTTP itself, against servers of this computer's own.
class DownloadTest < Minitest::Test
  BODY = ("a file " * 500).freeze
  SHA = Digest::SHA256.hexdigest(BODY)

  # A log that keeps each line it is told.
  class Lines
    attr_reader :lines

    def initialize
      @lines = Queue.new
    end

    def puts(line)
      @lines << line
    end

    def to_a
      Array.new(@lines.size) { @lines.pop }
    end
  end

  def setup
    @servers = []
    @dir = Dir.mktmpdir
  end

  def teardown
    @servers.each(&:stop)
    FileUtils.rm_rf(@dir)
  end

  def serve(routes = {}, **)
    LoopbackServer.new(routes, **).tap { |server| @servers << server }
  end

  def path(name = "file")
    File.join(@dir, name)
  end

  def test_read_gives_what_the_url_serves
    server = serve("/page" => [200, {}, BODY])

    assert_equal BODY, Outfit::Download.read(server.url("/page"))
  end

  def test_read_follows_a_redirect_to_a_path_and_one_to_another_server
    other = serve("/there" => [200, {}, "over there"])
    server = serve("/here" => [302, { "Location" => "/page" }, ""], "/page" => [200, {}, "right here"], "/far" => [301, { "Location" => other.url("/there") }, ""])

    assert_equal "right here", Outfit::Download.read(server.url("/here"))
    assert_equal "over there", Outfit::Download.read(server.url("/far"))
  end

  def test_read_gives_up_on_redirects_that_never_end
    server = serve("/loop" => [302, { "Location" => "/loop" }, ""])
    error = assert_raises(Outfit::Error) { Outfit::Download.read(server.url("/loop")) }

    assert_match(%r{\Ahttp://127\.0\.0\.1:\d+/loop redirected more than 5 times\z}, error.message)
    assert_equal Outfit::Download::REDIRECTS + 1, server.requests.size
  end

  def test_read_asks_a_proxy_for_a_server_that_the_environment_names_one_for
    proxy = serve("http://192.0.2.1/file" => [200, {}, "by proxy"])

    assert_equal "by proxy", Outfit::Download.read("http://192.0.2.1/file", env: { "http_proxy" => proxy.url("") })
    assert_equal ["GET http://192.0.2.1/file"], proxy.calls
  end

  def test_a_url_that_is_not_http_or_https_raises
    ["ftp://127.0.0.1/file", "file:///etc/hosts", "http:file", "http:///file"].each do |url|
      error = assert_raises(Outfit::Error) { Outfit::Download.read(url) }

      assert_equal "#{url} is not an http or https URL", error.message
    end
  end

  def test_each_kind_of_answer_that_is_no_success_raises_its_own_error
    server = serve("/denied" => [403, {}, ""], "/login" => [401, {}, ""], "/gone" => [404, {}, ""], "/removed" => [410, {}, ""], "/bad" => [400, {}, ""],
      "/slow" => [429, {}, ""], "/down" => [503, {}, ""], "/timeout" => [408, {}, ""])
    {
      "/denied" => [Outfit::Download::Refused, 403],
      "/login" => [Outfit::Download::Refused, 401],
      "/gone" => [Outfit::Download::Missing, 404],
      "/removed" => [Outfit::Download::Missing, 410],
      "/bad" => [Outfit::Download::Unsuccessful, 400],
      "/slow" => [Outfit::Download::Unavailable, 429],
      "/down" => [Outfit::Download::Unavailable, 503],
      "/timeout" => [Outfit::Download::Unavailable, 408],
    }.each do |route, (kind, status)|
      error = assert_raises(Outfit::Download::Unsuccessful) { Outfit::Download.read(server.url(route)) }

      assert_instance_of kind, error, route
      assert_equal status, error.status, route
      assert_equal "could not download #{server.url(route)}: #{status} X", error.message, route
    end
  end

  def test_a_server_that_cannot_be_reached_raises_unreachable
    error = assert_raises(Outfit::Download::Unreachable) { Outfit::Download.read("http://127.0.0.1:1/file") }

    assert_match(%r{\Acould not download http://127\.0\.0\.1:1/file: }, error.message)
  end

  def test_a_body_that_ends_before_its_length_raises_unreachable
    server = serve("/short" => [200, { "Content-Length" => "1000" }, "only this"])
    error = assert_raises(Outfit::Download::Unreachable) { Outfit::Download.read(server.url("/short")) }

    assert_match(%r{\Acould not download .*/short: }, error.message)
  end

  def test_read_tries_again_after_each_wait_it_is_given_and_says_so
    answers = [[503, {}, ""], [503, {}, ""], [200, {}, BODY]]
    server = serve("/page" => -> { answers.shift })
    log = Lines.new

    assert_equal BODY, Outfit::Download.read(server.url("/page"), waits: [0, 0], log:)
    assert_equal [
      "could not download #{server.url('/page')}: 503 X; trying again in 0 seconds (2 of 3)",
      "could not download #{server.url('/page')}: 503 X; trying again in 0 seconds (3 of 3)",
    ], log.to_a
  end

  def test_read_tries_again_after_a_server_that_cannot_be_reached
    log = Lines.new
    url = HangUpServer.new.tap { |server| @servers << server }.url("/file")

    assert_raises(Outfit::Download::Unreachable) { Outfit::Download.read(url, waits: [0], log:) }
    assert_match(/\Acould not download #{Regexp.escape(url)}: .*; trying again in 0 seconds \(2 of 2\)\z/, log.to_a.fetch(0))
  end

  def test_read_gives_up_when_the_waits_are_spent
    server = serve("/page" => [503, {}, ""])

    assert_raises(Outfit::Download::Unavailable) { Outfit::Download.read(server.url("/page"), waits: [0, 0]) }
    assert_equal 3, server.requests.size
  end

  def test_read_does_not_try_again_after_an_answer_that_will_not_change
    server = serve("/gone" => [404, {}, ""])

    assert_raises(Outfit::Download::Missing) { Outfit::Download.read(server.url("/gone"), waits: [0, 0]) }
    assert_equal 1, server.requests.size
  end

  def test_save_keeps_the_file_the_url_serves_when_its_sha256_is_the_one_pinned
    server = serve("/file" => [200, {}, BODY])
    saved = Outfit::Download.save(server.url("/file"), to: path("nested/file"), sha256: SHA.upcase)

    assert_equal path("nested/file"), saved
    assert_equal BODY, File.read(saved)
    refute File.exist?("#{saved}.part")
  end

  def test_save_downloads_nothing_for_a_file_that_is_there_with_the_sha256_pinned
    server = serve("/file" => [200, {}, BODY])
    2.times { Outfit::Download.save(server.url("/file"), to: path, sha256: SHA) }

    assert_equal ["/file"], server.requests
  end

  def test_save_replaces_a_file_that_is_there_with_another_sha256
    server = serve("/file" => [200, {}, BODY])
    File.write(path, "an older file")
    Outfit::Download.save(server.url("/file"), to: path, sha256: SHA)

    assert_equal BODY, File.read(path)
  end

  def test_save_keeps_nothing_of_a_file_whose_sha256_is_not_the_one_pinned
    server = serve("/file" => [200, {}, "#{BODY}, changed"])
    error = assert_raises(Outfit::Download::Mismatch) { Outfit::Download.save(server.url("/file"), to: path, sha256: SHA) }

    assert_equal [Digest::SHA256.hexdigest("#{BODY}, changed"), SHA], [error.actual, error.expected]
    assert_match(%r{\Ahttp://127\.0\.0\.1:\d+/file has SHA-256 \h{64}, but #{SHA} was expected\. The file changed since it was pinned}, error.message)
    assert_empty Dir.children(@dir).grep_v(/\.lock\z/)
  end

  def test_save_tries_again_after_each_wait_it_is_given
    answers = [[503, {}, ""], [200, {}, BODY]]
    server = serve("/file" => -> { answers.shift })
    Outfit::Download.save(server.url("/file"), to: path, sha256: SHA, waits: [0])

    assert_equal BODY, File.read(path)
  end

  def test_save_logs_in_with_the_credentials_it_is_given_decoded
    server = serve({ "/file" => [200, {}, BODY] }, credentials: "us@er:p:ss")
    Outfit::Download.save(server.url("/file"), to: path, sha256: SHA, credentials: "us%40er:p%3Ass")

    assert_equal BODY, File.read(path)
  end

  def test_save_keeps_its_credentials_through_a_redirect_on_the_same_server
    server = serve({ "/start" => [302, { "Location" => "/file" }, ""], "/file" => [200, {}, BODY] }, credentials: "user:pass")
    Outfit::Download.save(server.url("/start"), to: path, sha256: SHA, credentials: "user:pass")

    assert_equal BODY, File.read(path)
    assert_equal 2, server.authorizations.compact.size
  end

  def test_save_leaves_its_credentials_behind_in_a_redirect_to_another_server
    other = serve("/file" => [200, {}, BODY])
    server = serve({ "/start" => [302, { "Location" => other.url("/file") }, ""] }, credentials: "user:pass")
    Outfit::Download.save(server.url("/start"), to: path, sha256: SHA, credentials: "user:pass")

    assert_equal BODY, File.read(path)
    assert_equal [nil], other.authorizations
  end

  def test_save_waits_for_another_download_of_the_same_file_and_says_so
    server = serve("/file" => [200, {}, BODY])
    log = Lines.new
    File.open("#{path}.lock", File::RDWR | File::CREAT, 0o644) do |lock|
      lock.flock(File::LOCK_EX)
      download = Thread.new { Outfit::Download.save(server.url("/file"), to: path, sha256: SHA, log:) }

      assert_equal "waiting for another download of file to finish", log.lines.pop(timeout: 30)
      assert_empty server.requests
      lock.flock(File::LOCK_UN)
      download.value
    end

    assert_equal BODY, File.read(path)
  end

  def test_save_waits_for_another_download_of_the_same_file_even_with_no_log
    server = serve("/file" => [200, {}, BODY])
    File.open("#{path}.lock", File::RDWR | File::CREAT, 0o644) do |lock|
      lock.flock(File::LOCK_EX)
      download = Thread.new { Outfit::Download.save(server.url("/file"), to: path, sha256: SHA) }
      sleep 0.01 until download.stop?

      assert_empty server.requests
      lock.flock(File::LOCK_UN)
      download.value
    end

    assert_equal BODY, File.read(path)
  end

  def test_a_redirect_from_https_to_plain_http_is_refused
    certificate = loopback_certificate
    plain = serve("/file" => [200, {}, BODY])
    secure = serve({ "/file" => [302, { "Location" => plain.url("/file") }, ""] }, tls: certificate.context)
    trust(certificate)
    error = assert_raises(Outfit::Error) { Outfit::Download.read(secure.url("/file")) }

    assert_equal "#{secure.url('/file')} redirected from HTTPS to plain HTTP (#{plain.url('/file')}); refusing", error.message
    assert_empty plain.requests
  end

  def test_a_server_that_speaks_https_is_read_when_its_certificate_is_trusted
    certificate = loopback_certificate
    secure = serve({ "/file" => [200, {}, BODY] }, tls: certificate.context)

    trust(certificate)

    assert_equal BODY, Outfit::Download.read(secure.url("/file"))
  end

  def test_a_server_whose_certificate_is_not_trusted_is_unreachable
    secure = serve({ "/file" => [200, {}, BODY] }, tls: loopback_certificate.context)

    assert_raises(Outfit::Download::Unreachable) { Outfit::Download.read(secure.url("/file")) }
  end

  # A self-signed certificate for 127.0.0.1, with the SSL context that serves
  # it. Each has a name of its own, since OpenSSL takes the first certificate
  # of a name it trusts for the issuer of every certificate of that name.
  Certificate = Struct.new(:pem, :context)

  def loopback_certificate
    key = OpenSSL::PKey::EC.generate("prime256v1")
    name = OpenSSL::X509::Name.parse("/CN=loopback-#{SecureRandom.hex(8)}")
    certificate = OpenSSL::X509::Certificate.new
    certificate.version = 2
    certificate.serial = 1
    certificate.subject = certificate.issuer = name
    certificate.public_key = key
    certificate.not_before = Time.now - 3600
    certificate.not_after = Time.now + 3600
    factory = OpenSSL::X509::ExtensionFactory.new(certificate, certificate)
    certificate.add_extension(factory.create_extension("subjectAltName", "IP:127.0.0.1"))
    certificate.add_extension(factory.create_extension("basicConstraints", "CA:TRUE", true))
    certificate.sign(key, "SHA256")
    context = OpenSSL::SSL::SSLContext.new
    context.cert = certificate
    context.key = key
    Certificate.new(certificate.to_pem, context)
  end

  # Makes OpenSSL trust +certificate+ for the rest of the run of the
  # tests, as Net::HTTP checks a server's certificate against the one
  # store that OpenSSL keeps for the whole process, which no environment
  # variable changes after OpenSSL has loaded. The certificate is one
  # this test made, for 127.0.0.1, and its key is gone with the test.
  def trust(certificate)
    OpenSSL::SSL::SSLContext::DEFAULT_CERT_STORE.add_cert(OpenSSL::X509::Certificate.new(certificate.pem))
  end
end
