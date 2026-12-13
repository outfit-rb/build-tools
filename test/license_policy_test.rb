# frozen_string_literal: true

require_relative "test_helper"
require_relative "../lib/outfit/license_policy"

class LicensePolicyTest < Minitest::Test
  def test_takes_the_least_restrictive_alternative_and_the_most_restrictive_part
    expected = {
      "MIT" => :notice_only,
      "Ruby OR BSD-2-Clause" => :notice_only,
      "BSDL" => :notice_only,
      "GPL-1.0-or-later OR Artistic-1.0-Perl" => :source_in_ruby,
      "Artistic-1.0-Perl AND MIT" => :source_in_ruby,
      "MIT OR Artistic-1.0-Perl" => :notice_only,
      "Artistic-1.0-Perl AND CC-BY-2.5" => :attribution,
      "GPL-3.0-or-later WITH GCC-exception-3.1" => :notice_only,
      "MIT AND MPL-2.0" => :file_level,
      "CC-BY-2.5" => :attribution,
      "Ruby AND BSD-3-Clause AND MIT AND OFL-1.1 AND CC-BY-2.5" => :attribution,
      "GPL-2.0-or-later" => :source_offer,
      "GPL-1.0-or-later" => :source_offer,
      "GPL-2.0-or-later WITH GCC-exception-2.0" => :notice_only,
      "Apache-2.0 WITH LLVM-exception" => :notice_only,
      "(MIT OR Apache-2.0) AND Unicode-3.0" => :notice_only,
      "Unicode-DFS-2016" => :forbidden,
      "WTFPL" => :forbidden,
      "0BSD" => :forbidden,
      "EPL-2.0" => :forbidden,
      "ICU" => :notice_only,
      "Unicode-3.0 AND ICU" => :notice_only,
      "CDLA-Permissive-2.0" => :notice_only,
      "dtoa AND BSD-2-Clause" => :notice_only,
      "HPND-Markus-Kuhn" => :notice_only,
      "Ruby-pty" => :notice_only,
      "LicenseRef-public-domain" => :notice_only,
      "LicenseRef-X0213-tables" => :notice_only,
      "LicenseRef-Unicode-mapping-files" => :notice_only,
      "LGPL-2.1-or-later WITH GCC-exception-2.0-note" => :notice_only,
      "GPL-3.0-or-later WITH Bison-exception-2.2" => :notice_only,
      "LGPL-3.0-or-later OR GPL-2.0-or-later" => :shared_library,
      "Zlib AND bzip2-1.0.6 AND CPL-1.0" => :forbidden,
      "CPL-1.0 OR LGPL-2.1-only" => :shared_library,
      "LGPL-2.1-only AND GPL-2.0-or-later" => :source_offer,
      "(MIT OR LGPL-2.1-or-later) AND Apache-2.0" => :notice_only,
      "GPL-2.0-only" => :forbidden,
      "AGPL-3.0-or-later" => :forbidden,
      "GPL-2.0-only WITH Classpath-exception-2.0" => :forbidden,
      "NOASSERTION" => :forbidden,
      "LicenseRef-unknown" => :forbidden,
      "" => :forbidden,
      "(MIT" => :forbidden,
      "MIT)" => :forbidden,
    }

    expected.each { |expression, category| assert_equal category, Outfit::LicensePolicy.category(expression), expression }
  end

  # docs/contributors/licensing.md rules each license both, for the
  # default ruby and the opt-in ruby, or opt-in only; a license with no
  # ruling is in neither.
  def test_only_a_license_ruled_for_both_rubies_may_be_in_the_default_ruby
    assert_equal [true, true, false, false], %w[MIT Artistic-1.0-Perl MPL-2.0 AGPL-3.0-only].map { |license| Outfit::LicensePolicy.allowed?(license, opt_in: false) }
    assert_equal [true, true, true, true, true, true, false, false], ["MIT", "Artistic-1.0-Perl", "CC-BY-2.5", "MPL-2.0", "LGPL-2.1-or-later", "GPL-2.0-or-later", "GPL-3.0-only", "Unlicense"].map { |license| Outfit::LicensePolicy.allowed?(license, opt_in: true) }
  end

  def test_an_apps_gems_must_be_notice_only
    assert Outfit::LicensePolicy.notice_only?("MIT OR GPL-3.0-only")
    refute Outfit::LicensePolicy.notice_only?("LGPL-2.1-or-later")
    refute Outfit::LicensePolicy.notice_only?("MPL-2.0")
    refute Outfit::LicensePolicy.notice_only?("Artistic-1.0-Perl")
    refute Outfit::LicensePolicy.notice_only?("AGPL-3.0-or-later")
  end

  # SPDX 2.3, annex D, binds AND tighter than OR, so an alternative joined
  # to another license keeps its parentheses, and a license that two of
  # the expressions name is named once.
  def test_code_under_several_expressions_is_under_all_of_them
    assert_equal "(Ruby OR BSD-2-Clause) AND Apache-2.0 AND BSD-2-Clause",
      Outfit::LicensePolicy.all_of(["Ruby OR BSD-2-Clause", "Apache-2.0", "BSD-2-Clause", "Apache-2.0"])
    assert_equal "Ruby AND BSD-3-Clause AND MIT", Outfit::LicensePolicy.all_of(["Ruby AND BSD-3-Clause", "MIT AND Ruby"])
    assert_equal "MIT", Outfit::LicensePolicy.all_of(["MIT"])
    assert_equal "Apache-2.0 WITH LLVM-exception AND MIT", Outfit::LicensePolicy.all_of(["Apache-2.0 WITH LLVM-exception", "MIT"])
    assert_equal "NOASSERTION", Outfit::LicensePolicy.all_of([])
    assert_equal "(Ruby OR BSD-2-Clause) AND MIT AND BSD-3-Clause", Outfit::LicensePolicy.all_of(["Ruby OR BSD-2-Clause", "(Ruby OR BSD-2-Clause) AND MIT", "BSD-3-Clause AND MIT"])
  end

  def test_the_licenses_and_exceptions_an_expression_names
    assert_equal %w[Apache-2.0 BSD-2-Clause LLVM-exception Ruby], Outfit::LicensePolicy.ids("(Ruby OR BSD-2-Clause) AND Apache-2.0 WITH LLVM-exception AND Ruby")
    assert_equal [], Outfit::LicensePolicy.ids("NOASSERTION")
  end

  def test_the_licenses_an_expression_names_leave_out_its_exceptions
    assert_equal %w[Apache-2.0 BSD-2-Clause Ruby], Outfit::LicensePolicy.licenses("(Ruby OR BSD-2-Clause) AND Apache-2.0 WITH LLVM-exception AND Ruby")
    assert_equal %w[GPL-3.0-or-later LGPL-2.1-or-later], Outfit::LicensePolicy.licenses("LGPL-2.1-or-later WITH GCC-exception-2.0-note AND GPL-3.0-or-later")
    assert_equal [], Outfit::LicensePolicy.licenses("NOASSERTION")
  end

  def test_a_gems_declared_licenses_are_alternatives
    assert_equal "Ruby OR BSD-2-Clause", Outfit::LicensePolicy.gem_license(%w[Ruby BSDL])
    assert_equal "MIT", Outfit::LicensePolicy.gem_license(%w[MIT MIT])
    assert_equal "NOASSERTION", Outfit::LicensePolicy.gem_license([])
  end
end
