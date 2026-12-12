# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/webpki_crates"
require_relative "../tasks/ruby_builder"

# The bundle a ruby holds, written from the pin's download: a PEM
# bundle as it is, and a crate of webpki-root-certs as the PEM bundle
# OpenSSL reads.
class RubyBuilderCaBundleTest < Minitest::Test
  def setup
    @work = Dir.mktmpdir("ca-bundle")
  end

  def teardown
    FileUtils.rm_rf(@work)
  end

  def test_a_pem_bundle_is_written_as_it_was_downloaded
    download = put("cacert-2020-01-01.pem", "## Bundle of CA Root Certificates\n")

    RubyBuilder::CaBundle.write(download, File.join(@work, "ruby", "libexec", "cert.pem"))

    assert_equal "## Bundle of CA Root Certificates\n", File.binread(File.join(@work, "ruby", "libexec", "cert.pem"))
  end

  def test_a_crate_of_webpki_root_certs_is_written_as_each_certificate_in_pem_after_its_name
    roots = { "Example Root CA" => certificate("Example Root CA"), "Ex\\\"ample\\\" Root R2" => certificate("Example Root R2") }
    download = put("webpki-root-certs-1.0.0.crate", crate("1.0.0", roots))

    RubyBuilder::CaBundle.write(download, File.join(@work, "cert.pem"))
    bundle = File.binread(File.join(@work, "cert.pem"))

    assert_equal(roots.values.map(&:to_der), bundle.scan(/-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----\n/m).map { |pem| OpenSSL::X509::Certificate.new(pem).to_der })
    assert_includes bundle, "\n\"Example Root CA\"\n-----BEGIN CERTIFICATE-----\n"
    assert_includes bundle, "\n\"Ex\\\"ample\\\" Root R2\"\n-----BEGIN CERTIFICATE-----\n"
    assert_includes bundle, "webpki-root-certs 1.0.0"
    assert(bundle.scan(%r{^[A-Za-z0-9+/=]+$}).all? { |line| line.size <= 64 })
  end

  def test_the_same_crate_makes_the_same_bundle
    download = put("webpki-root-certs-1.0.0.crate", crate("1.0.0", { "Example Root CA" => certificate("Example Root CA") }))

    assert_equal RubyBuilder::CaBundle.pem(File.binread(download)), RubyBuilder::CaBundle.pem(File.binread(download))
  end

  def test_a_crate_whose_source_holds_no_certificate_it_can_read_is_refused
    unread = "   // \"Example Root CA\"\n   CertificateDer::from_slice(&[0x30, 0x82]),\n"
    [{}, unread].each do |roots|
      error = assert_raises(RuntimeError) { RubyBuilder::CaBundle.pem(crate("1.0.0", roots)) }

      assert_match %r{webpki-root-certs-1\.0\.0/src/lib\.rs}, error.message
    end
  end

  def test_a_crate_with_no_source_is_refused
    error = assert_raises(RuntimeError) { RubyBuilder::CaBundle.pem(WebpkiCrates.gzip(WebpkiCrates.tar("webpki-root-certs-1.0.0/README.md" => "# webpki-root-certs\n"))) }

    assert_match(%r{src/lib\.rs}, error.message)
  end

  private def put(name, bytes)
    File.join(@work, name).tap { |path| File.binwrite(path, bytes) }
  end

  private def certificate(name) = WebpkiCrates.certificate(name)
  private def crate(version, roots) = WebpkiCrates.crate(version, roots)
end
