# frozen_string_literal: true

require "openssl"
require "rubygems/package"
require "stringio"
require "zlib"

# Crates of webpki-root-certs, written here as crates.io serves them: a
# gzipped tar whose src/lib.rs lists each root certificate as
# webpki-root-certs' codegen test writes it.
module WebpkiCrates
  # A self-signed certificate whose subject's common name is +name+.
  def self.certificate(name)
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
  # +roots+ (each name, as Rust's Debug writes it, with its certificate),
  # or holds +roots+ itself when it is a String.
  def self.crate(version, roots)
    entries = roots.is_a?(String) ? roots : roots.map { |name, cert| "   // \"#{name}\"\n   CertificateDer::from_slice(#{escaped(cert.to_der)}),\n" }.join
    source = "use pki_types::CertificateDer;\n\npub const TLS_SERVER_ROOT_CERTS: &[CertificateDer<'static>] = &[\n#{entries}];\n"
    gzip(tar("webpki-root-certs-#{version}/Cargo.toml" => "[package]\n", "webpki-root-certs-#{version}/src/lib.rs" => source))
  end

  def self.escaped(der) = "b\"#{der.bytes.map { |byte| format('\\x%02X', byte) }.join}\""

  # A tar of +files+, each text by its path.
  def self.tar(files)
    StringIO.new.tap do |io|
      Gem::Package::TarWriter.new(io) { |writer| files.each { |path, text| writer.add_file_simple(path, 0o644, text.bytesize) { |file| file.write(text) } } }
    end.string
  end

  def self.gzip(bytes)
    StringIO.new.tap { |io| Zlib::GzipWriter.wrap(io) { |gz| gz.write(bytes) } }.string
  end
end
