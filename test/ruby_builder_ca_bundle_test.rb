# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/ruby_builder"
require "openssl"
require "rubygems/package"
require "stringio"
require "zlib"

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
    error = assert_raises(RuntimeError) { RubyBuilder::CaBundle.pem(gzip(tar("webpki-root-certs-1.0.0/README.md" => "# webpki-root-certs\n"))) }

    assert_match(%r{src/lib\.rs}, error.message)
  end

  private def put(name, bytes)
    File.join(@work, name).tap { |path| File.binwrite(path, bytes) }
  end

  # A self-signed certificate whose subject's common name is +name+.
  private def certificate(name)
    key = OpenSSL::PKey::EC.generate("prime256v1")
    cert = OpenSSL::X509::Certificate.new
    cert.version = 2
    cert.serial = 1
    cert.subject = cert.issuer = OpenSSL::X509::Name.new([["CN", name]])
    cert.public_key = key
    cert.not_before = Time.at(0)
    cert.not_after = Time.at(0) + (86_400 * 365)
    cert.sign(key, OpenSSL::Digest.new("SHA256"))
    cert
  end

  # webpki-root-certs' crate at +version+, whose src/lib.rs lists
  # +roots+ (each name, as Rust's Debug writes it, with its certificate)
  # as webpki-root-certs' codegen test writes them, or holds +roots+
  # itself when it is a String.
  private def crate(version, roots)
    entries = roots.is_a?(String) ? roots : roots.map { |name, cert| "   // \"#{name}\"\n   CertificateDer::from_slice(#{escaped(cert.to_der)}),\n" }.join
    source = "use pki_types::CertificateDer;\n\npub const TLS_SERVER_ROOT_CERTS: &[CertificateDer<'static>] = &[\n#{entries}];\n"
    gzip(tar("webpki-root-certs-#{version}/Cargo.toml" => "[package]\n", "webpki-root-certs-#{version}/src/lib.rs" => source))
  end

  private def escaped(der) = "b\"#{der.bytes.map { |byte| format('\\x%02X', byte) }.join}\""

  private def tar(files)
    StringIO.new.tap do |io|
      Gem::Package::TarWriter.new(io) { |writer| files.each { |path, text| writer.add_file_simple(path, 0o644, text.bytesize) { |file| file.write(text) } } }
    end.string
  end

  private def gzip(bytes)
    StringIO.new.tap { |io| Zlib::GzipWriter.wrap(io) { |gz| gz.write(bytes) } }.string
  end
end
