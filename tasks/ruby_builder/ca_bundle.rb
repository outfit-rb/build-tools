# frozen_string_literal: true

require "fileutils"
require "rubygems/package"
require "stringio"
require "zlib"

class RubyBuilder
  # The CA bundle each ruby holds, which its OpenSSL verifies TLS
  # connections against wherever Certificates or SystemCertificates
  # points it there: made from the file that the pin ca-certificates of
  # inputs/sources.yml downloads, and written where the ruby keeps its
  # bundle. RubyBuild writes it into the Ruby it builds for a desktop,
  # and Mobile into a phone's ruby.
  #
  # The pin is either a PEM bundle, which the ruby holds as it is, or
  # webpki-root-certs' crate. In that crate rustls publishes, under
  # CDLA-Permissive-2.0, the root certificates Mozilla trusts for TLS,
  # from the Common CA Database's report of Mozilla's root store, as the
  # bytes of each certificate's DER in a Rust byte string, which no
  # OpenSSL reads. The Common CA Database serves the same report as PEM,
  # but at one address whose answer changes with the store, so no
  # version and SHA-256 can pin it, while crates.io never overwrites a
  # version once it is published. So the ruby holds each certificate of
  # the crate re-encoded as PEM, the same bytes in Base64, under the
  # name the crate gives it.
  module CaBundle
    # A certificate in webpki-root-certs' src/lib.rs, as its codegen
    # test writes it: a comment with its name, as Rust's Debug writes a
    # string, then each byte of its DER as \xHH.
    CERTIFICATE = %r{^ *// (?<name>"[^\n]*")\n *CertificateDer::from_slice\(b"(?<der>(?:\\x\h{2})+)"\),$}

    # Writes at +to+ the bundle made from +download+, the pin's file as
    # the download cache holds it, named for its URL.
    def self.write(download, to)
      FileUtils.mkdir_p(File.dirname(to))
      return FileUtils.cp(download, to) unless File.extname(download) == ".crate"

      File.binwrite(to, pem(File.binread(download)))
    end

    # The PEM bundle of the certificates in +crate+, the bytes of a
    # crate of webpki-root-certs: a header that names the crate, then
    # each certificate after its name, in the crate's order.
    def self.pem(crate)
      path, source = source(crate)
      found = source.scan(CERTIFICATE)
      all = source.scan("CertificateDer::from_slice(").size
      raise "#{path} holds #{found.size} certificates as webpki-root-certs writes them, of #{all}" if found.empty? || found.size != all

      crate = path.split("/").first.sub(/-(?=\d+\.\d+\.\d+\z)/, " ")
      header = "# The Common CA Database's root certificates that Mozilla trusts for TLS,\n" \
        "# from #{crate}, under CDLA-Permissive-2.0.\n"
      found.reduce(header) do |bundle, (name, der)|
        "#{bundle}\n#{name}\n-----BEGIN CERTIFICATE-----\n#{[[der.gsub('\\x', '')].pack('H*')].pack('m48')}-----END CERTIFICATE-----\n"
      end
    end

    # The path of src/lib.rs in +crate+, and its text.
    private_class_method def self.source(crate)
      Zlib::GzipReader.wrap(StringIO.new(crate)) do |gzip|
        Gem::Package::TarReader.new(gzip).each do |entry|
          return [entry.full_name, entry.read.force_encoding(Encoding::UTF_8)] if entry.full_name.match?(%r{\A[^/]+/src/lib\.rs\z})
        end
      end
      raise "the crate holds no src/lib.rs"
    end
  end
end
