# frozen_string_literal: true

# The CA bundle a ruby carries, byte for byte, which the license audit
# pins by SHA-256 (inputs/licenses.yml): the one Fledge pins for its
# rubies (+curl+). A test that audits a ruby writes it where its
# platform's ruby holds libexec/cert.pem.
module CaBundles
  DIR = File.expand_path("../fixtures", __dir__)

  def self.curl = File.binread(File.join(DIR, "cacert-curl.pem"))
end
