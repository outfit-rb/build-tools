# frozen_string_literal: true

# The CA bundle a runtime carries, byte for byte, which the license audit
# pins by SHA-256 (runtime/licenses.yml): the one Fledge pins for its
# runtimes (+curl+). A test that audits a runtime writes it where its
# platform's runtime holds libexec/cert.pem.
module CaBundles
  DIR = File.expand_path("../fixtures", __dir__)

  def self.curl = File.binread(File.join(DIR, "cacert-curl.pem"))
end
