# frozen_string_literal: true

# The CA bundle a ruby carries, byte for byte, which the license audit
# holds to the SHA-256 inputs/licenses.yml records: the one
# RubyBuilder::CaBundle makes from the crate Outfit pins (+pinned+). A
# test that audits a ruby writes it where its platform's ruby holds
# libexec/cert.pem.
module CaBundles
  DIR = File.expand_path("../fixtures", __dir__)

  def self.pinned = File.binread(File.join(DIR, "ca-bundle.pem"))
end
