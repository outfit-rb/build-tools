# frozen_string_literal: true

# SPDX-FileComment: Adapted from test/license_audit_test.rb on Fledge's
#   spike/permissive branch (58edf27d27912d062ccfa5c4960533a220c9eb24).
require_relative "test_helper"
require_relative "support/license_audit_tree"

# The notices the license audit writes, whatever Ruby's default external
# encoding. The test sets that encoding for the whole process, so
# Minitest runs it before the tests that run on threads, such as those
# of LicenseAuditTest, and never beside them.
class LicenseAuditEncodingTest < Minitest::Test
  include LicenseAuditTree

  # Ruby's LEGAL and the license texts hold non-ASCII bytes, and a build
  # in a container has no locale, so Ruby's default external encoding is
  # US-ASCII there: the texts are read as UTF-8 whatever it is, as they
  # are written.
  def test_notices_read_license_texts_as_utf8_whatever_the_default_encoding
    write_gem("ghost", "1.0.0", ["MIT"])
    File.delete(File.join(@tree, "lib/ruby/gems/4.1.0+5/gems/ghost-1.0.0/LICENSE.txt"))
    audit_run = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, outfit: "0.0.0", opt_in: true, readers: TestReaders.all)
    report = audit_run.call
    default = Encoding.default_external
    verbose = $VERBOSE
    $VERBOSE = nil
    Encoding.default_external = Encoding::US_ASCII
    begin
      notices = LicenseAudit::Notices.new(report, origin: ORIGIN, map: audit_run.map, version: audit_run.ruby_version, legal: LEGAL)
      text = notices.text

      assert_equal ["gem-ghost-1.0.0"], notices.missing
      assert_equal Encoding::UTF_8, text.encoding
      assert text.valid_encoding?
    ensure
      Encoding.default_external = default
      $VERBOSE = verbose
    end
  end
end
