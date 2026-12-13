# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/license_audit"

# Ruby's LEGAL as the license audit reads it, from excerpts of the
# LEGAL of ruby/ruby 30054fe83a.
class LicenseAuditLegalTest < Minitest::Test
  LEGAL = <<~LEGAL
    # -*- rdoc -*-

    = LEGAL NOTICE INFORMATION
    --------------------------

    All the files in this distribution are covered under either the Ruby's
    license (see the file COPYING) or public-domain except some files
    mentioned below.

    [ccan/list/list.h]

      This file is licensed under the {MIT License}[rdoc-ref:@MIT+License].

    [ext/psych]
    [test/psych]

      The files under these directories are under the following license.

      >>>
        Copyright 2009:: Aaron Patterson, et al.

    [ext/json/vendor/fast_float_parser.h]
      This file is adapted from the Fast Float C++ library by The fast_float authors https://github.com/fastfloat/fast_float
      It is licensed under the MIT License

    == MIT License
    >>>
          Permission is hereby granted, free of charge, to any person obtaining
          a copy of this software and associated documentation files (the
          "Software"), to deal in the Software without restriction.

          Copyright [yyyy] [name of copyright owner]
  LEGAL

  # Each path is on a line of its own; paths on lines one after another
  # share the terms that follow them; the preamble and the sections at
  # the end list no path.
  def test_legal_lists_each_entrys_paths_with_the_terms_that_follow_them
    legal = LicenseAudit::Legal.new(LEGAL)

    assert_equal [["ccan/list/list.h"], ["ext/psych", "test/psych"], ["ext/json/vendor/fast_float_parser.h"]], legal.entries.map(&:paths)
    assert_equal %w[ccan/list/list.h ext/psych test/psych ext/json/vendor/fast_float_parser.h], legal.paths
    assert_includes legal.entries.last.lines, "  It is licensed under the MIT License"
  end

  # A path listed twice is one path.
  def test_a_path_listed_twice_is_listed_once
    legal = LicenseAudit::Legal.new("[a.c]\n\n  Terms.\n\n[a.c]\n\n  Other terms.\n")

    assert_equal ["a.c"], legal.paths
    assert_equal 2, legal.entries.size
  end

  # LEGAL is readable in the form it has had since 2020, and not once
  # its paths aren't in brackets, as before 2020, once paths come with
  # no terms, or once terms refer to a section it doesn't have.
  def test_legal_is_unreadable_once_its_form_changes
    assert_nil LicenseAudit::Legal.new(LEGAL).unreadable

    before = "= LEGAL NOTICE INFORMATION\n\nregex.c:\n\n  Onigmo (Oniguruma-mod) LICENSE\n"
    assert_equal "it lists no path in brackets", LicenseAudit::Legal.new(before).unreadable
    assert_equal "ext/a.c, ext/b.c come with no terms", LicenseAudit::Legal.new("[ext/a.c]\n\n[ext/b.c]\n\n== MIT License\n").unreadable
    renamed = LEGAL.sub("== MIT License", "== The MIT License").sub("{MIT License}[rdoc-ref:@MIT+License]", "{MIT}[rdoc-label:label-MIT+License]")
    assert_equal "its terms refer to the section MIT License, which it doesn't have", LicenseAudit::Legal.new(renamed).unreadable
  end
end
