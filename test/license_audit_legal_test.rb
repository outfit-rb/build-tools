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

  # Entries with the terms of the excerpts' MIT License, each in a form
  # LEGAL has given them: a sentence that refers to the section, a library
  # under the following license with its copyright, the section's words
  # quoted under a copyright, and a link for a license.
  TERMS = <<~LEGAL
    #{LEGAL.split('== MIT License').first}
    [lib/bundler/vendor/thor]

      Thor is under the following license.

      >>>
        Copyright (c) 2008 Yehuda Katz, Eric Hodel, et al.

        {MIT License}[rdoc-ref:@MIT+License]

    [lib/bundler/vendor/pub_grub]

      pub_grub is under the following license.

      >>>
        Copyright (c) 2018 John Hawthorn

        {MIT License}[rdoc-label:label-MIT+License]

    [spec/mspec]

      mspec is under the following license.

      >>>
        Copyright (c) 2008:: Engine Yard, Inc. All rights reserved.

        Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
        documentation files (the "Software"), to deal in the Software without restriction.
        Copyright [yyyy] [name of copyright owner]

    [enc/trans/ucm/windows-950-2000.ucm]

      >>>
        Copyright (C) 2001-2002:: International Business Machines
                                  Corporation and others.  All Rights Reserved.

    [enc/trans/ucm/glibc-BIG5-2.3.3.ucm]

      >>>
        Copyright (C) 2001-2005:: International Business Machines
                                  Corporation and others.  All Rights Reserved.

    [ccan/str/str.h]

      These files are licensed under the {CC0}[https://creativecommons.org/choose/zero/].

    [ccan/check_type/check_type.h]

      These files are licensed under the {Creative Commons Zero}[https://creativecommons.org/choose/zero/].

    == MIT License
    #{LEGAL.split('== MIT License').last}
  LEGAL

  def terms(legal, path, pins)
    legal.terms(legal.entries.find { |entry| entry.paths.include?(path) }, pins)
  end

  # Terms are the same when they differ only in their whitespace, in the
  # name a sentence gives the entry's own code, in the copyright lines
  # over a pinned section, whether referred to or quoted, and in a link's
  # label; any other word counts, a copyright over other terms among them.
  def test_two_entries_have_the_same_terms_exactly_when_their_words_are_the_same
    legal = LicenseAudit::Legal.new(TERMS)
    pins = { "MIT License" => legal.section_digest("MIT License") }

    assert_equal "<own> is under the following license. | §MIT License", terms(legal, "lib/bundler/vendor/thor", pins)
    assert_equal terms(legal, "lib/bundler/vendor/thor", pins), terms(legal, "lib/bundler/vendor/pub_grub", pins)
    assert_equal terms(legal, "lib/bundler/vendor/thor", pins), terms(legal, "spec/mspec", pins)
    assert_equal "This file is licensed under the §MIT License.", terms(legal, "ccan/list/list.h", pins)
    assert_equal "This file is adapted from the Fast Float C++ library by The fast_float authors https://github.com/fastfloat/fast_float " \
      "It is licensed under the MIT License", terms(legal, "ext/json/vendor/fast_float_parser.h", pins)
    refute_equal terms(legal, "enc/trans/ucm/windows-950-2000.ucm", pins), terms(legal, "enc/trans/ucm/glibc-BIG5-2.3.3.ucm", pins)
    assert_equal "These files are licensed under the <https://creativecommons.org/choose/zero/>.", terms(legal, "ccan/str/str.h", pins)
    assert_equal terms(legal, "ccan/str/str.h", pins), terms(legal, "ccan/check_type/check_type.h", pins)
  end

  # Terms that refer to a section count only while its words are the
  # ones pinned: a section a person hasn't read could say anything.
  def test_terms_that_refer_to_a_section_whose_words_are_not_pinned_are_none
    legal = LicenseAudit::Legal.new(TERMS)
    changed = LicenseAudit::Legal.new(TERMS.sub("to deal in the Software without restriction.\n\n", "to deal in the Software.\n\n"))
    pins = { "MIT License" => legal.section_digest("MIT License") }

    assert_nil terms(legal, "ccan/list/list.h", {})
    assert_nil terms(changed, "ccan/list/list.h", pins)
    assert_nil terms(changed, "lib/bundler/vendor/thor", pins)
    assert_equal "<own> is under the following license. | > Copyright (c) 2008:: Engine Yard, Inc. All rights reserved. " \
      "Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files " \
      "(the \"Software\"), to deal in the Software without restriction. Copyright [yyyy] [name of copyright owner]",
      terms(changed, "spec/mspec", pins)
  end
end
