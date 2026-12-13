# frozen_string_literal: true

require_relative "test_helper"
require_relative "license_audit_legal_test"

# The license of a path Ruby's LEGAL lists and the license map doesn't
# name, from the terms of the paths the map names.
class LicenseAuditLegalMapTest < Minitest::Test
  LEGAL = LicenseAudit::Legal.new(LicenseAuditLegalTest::TERMS)

  # A map whose legal parts are +parts+, path by license, with the MIT
  # License of LEGAL pinned.
  def map(parts, pins: { "MIT License" => LEGAL.section_digest("MIT License") })
    legal = parts.map { |paths, license| { "paths" => paths, "license" => license }.compact }
    { "components" => [{ "id" => "ruby", "legal" => legal, "legal_sections" => pins }, { "id" => "openssl" }] }
  end

  # The map knows a path's license by the terms of a path it names under
  # one license: those of the path's own entry, or of another entry
  # whose terms are the same.
  def test_a_path_has_the_license_of_a_named_path_whose_terms_are_its_own
    mapped = LicenseAudit::LegalMap.new(LEGAL, map([[["lib/bundler/vendor/thor"], "MIT"], [["ccan/str/str.h"], "CC0-1.0"], [["ext/psych"], "MIT"]]))
    pub_grub = mapped.recognize("lib/bundler/vendor/pub_grub")

    assert_equal %w[
      ccan/list/list.h
      test/psych
      lib/bundler/vendor/pub_grub
      spec/mspec
      enc/trans/ucm/windows-950-2000.ucm
      enc/trans/ucm/glibc-BIG5-2.3.3.ucm
      ccan/check_type/check_type.h
      ext/json/vendor/fast_float_parser.h
].sort, mapped.unnamed.sort
    assert_equal ["MIT", "lib/bundler/vendor/thor"], [pub_grub.license, pub_grub.like]
    assert_equal "Ruby's LEGAL lists lib/bundler/vendor/pub_grub under the terms of lib/bundler/vendor/thor, MIT, and inputs/licenses.yml's legal doesn't name it",
      pub_grub.to_s
    assert_equal "CC0-1.0", mapped.recognize("ccan/check_type/check_type.h").license
    assert_equal ["MIT", "ext/psych"], mapped.recognize("test/psych").to_h.values_at(:license, :like)
    assert_equal "MIT", mapped.recognize("spec/mspec").license
    assert_nil mapped.recognize("ccan/list/list.h")
  end

  # Terms whose license the map doesn't give once, and terms that refer
  # to a section that isn't pinned, give a path none: a person maps it.
  def test_a_path_has_no_license_when_the_map_gives_its_terms_none_or_several
    windows950 = [["enc/trans/ucm/windows-950-2000.ucm"], "Unicode-3.0 AND ICU"]

    assert_nil LicenseAudit::LegalMap.new(LEGAL, map([windows950])).recognize("enc/trans/ucm/glibc-BIG5-2.3.3.ucm")
    assert_nil LicenseAudit::LegalMap.new(LEGAL, map([[["lib/bundler/vendor/thor"], "MIT"], [["spec/mspec"], "MIT-0"]])).recognize("lib/bundler/vendor/pub_grub")
    assert_nil LicenseAudit::LegalMap.new(LEGAL, map([[["lib/bundler/vendor/thor"], nil]])).recognize("lib/bundler/vendor/pub_grub")
    assert_nil LicenseAudit::LegalMap.new(LEGAL, map([[["lib/bundler/vendor/thor"], "MIT"]], pins: {})).recognize("lib/bundler/vendor/pub_grub")
  end
end
