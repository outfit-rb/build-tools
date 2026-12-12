# frozen_string_literal: true

require "fileutils"

class RubyBuilder
  # The CA bundle each ruby holds, which its OpenSSL verifies TLS
  # connections against wherever Certificates or SystemCertificates
  # points it there: the file that the pin ca-certificates of
  # inputs/sources.yml downloads, written where the ruby keeps its
  # bundle. RubyBuild writes it into the Ruby it builds for a desktop,
  # and Mobile into a phone's ruby.
  module CaBundle
    # Writes at +to+ the bundle of +download+, the pin's file as the
    # download cache holds it.
    def self.write(download, to)
      FileUtils.mkdir_p(File.dirname(to))
      FileUtils.cp(download, to)
    end
  end
end
