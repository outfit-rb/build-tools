# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/license_audit"
require "tmpdir"

# What the words of a comment say of copyright and terms, by the license
# map's list of terms.
class LicenseAuditTermsTest < Minitest::Test
  GRANT = "Permission is hereby granted,\nfree of charge, to any person, provided that the above copyright notice is kept."
  LIST = [
    { "license" => "MIT", "words" => GRANT },
    { "license" => "MIT", "words" => "released under the MIT License" },
    { "why" => "No terms.", "words" => "All rights reserved." },
    { "why" => "A wish", "carry" => true, "words" => "Freely usable, with thanks." },
  ].freeze

  def read(text, list: LIST)
    LicenseAudit::Terms.new(list, notices: "").read(text.lines(chomp: true))
  end

  def test_words_give_their_license_whatever_their_capitals_punctuation_and_lines
    reading = read("PERMISSION IS HEREBY GRANTED, free\nof charge -- to any person -- provided that the above ``copyright notice'' is kept")

    assert_equal ["MIT"], reading.licenses
    assert_nil reading.unknown
  end

  def test_a_comment_whose_words_nobody_listed_says_which
    reading = read("#{GRANT}\nThis file is licensed under the Example License.")

    assert_equal ["MIT"], reading.licenses
    assert_equal "this file is licensed under the example license", reading.unknown
    assert_equal "permission is hereby granted to nobody", read("Permission is hereby granted to nobody").unknown
  end

  # A shorter entry never takes words out of a longer one's.
  def test_the_longest_entry_is_looked_for_first
    list = [{ "why" => "Beside it.", "words" => "copyright notice" }, *LIST]

    assert_equal ["MIT"], read(GRANT, list:).licenses
    assert_nil read(GRANT, list:).unknown
  end

  def test_a_line_that_states_a_copyright_is_one_of_the_statements
    {
      "ffi.c - Copyright (c) 2011  Anthony Green" => "Copyright (c) 2011 Anthony Green",
      "@copyright  Copyright (C) 2011 Yukihiro Matsumoto" => "Copyright (C) 2011 Yukihiro Matsumoto",
      "Copyright, 2018, by Samuel Williams." => "Copyright, 2018, by Samuel Williams.",
      "(c) Copyright 1998 by Akinori Ito." => "(c) Copyright 1998 by Akinori Ito.",
      "Copyright Patrick Powell 1995" => "Copyright Patrick Powell 1995",
      "© 2015 Unicode, Inc." => "© 2015 Unicode, Inc.",
    }.each { |line, statement| assert_equal [statement], read(line).copyrights, line }
  end

  def test_a_licenses_own_words_on_copyright_state_none
    ["THE COPYRIGHT HOLDERS BE LIABLE FOR 1000 CLAIMS", "retain the above copyright notice", "the copyright owner that is granting it", "COPYRIGHT_2001"].each do |line|
      assert_empty read(line).copyrights, line
    end
  end

  # The name can be on the line after the year, and a list of holders goes
  # on past a comma.
  def test_a_statement_goes_on_to_the_line_that_has_its_name
    assert_equal ["Copyright (c) 1990, 1993 The Regents. All rights reserved."], read("Copyright (c) 1990, 1993\n\tThe Regents.  All rights reserved.\n").copyrights
    assert_equal ["Copyright (C) 1984 Free Software Foundation, Inc."], read("Copyright (C) 1984 Free Software Foundation,\nInc.\n").copyrights
    assert_equal ["Copyright (C) 2003"], read("Copyright (C) 2003\n\nReads a file.\n").copyrights
    assert_equal ["Copyright (c) 2001 Ada", "Copyright (c) 2002 Bo"], read("Copyright (c) 2001 Ada\nCopyright (c) 2002 Bo\n").copyrights
  end

  def test_the_notices_carry_the_words_that_give_a_license_and_those_the_map_says_to
    terms = read("#{GRANT} All rights reserved. Freely usable, with thanks.").terms

    assert_equal({ "MIT" => true, "No terms." => false, "A wish" => true }, terms.to_h { |term| [term.license || term.why, term.carry] })
  end

  def test_an_entry_can_take_its_words_from_a_file_of_the_notices
    Dir.mktmpdir do |notices|
      File.write(File.join(notices, "LICENSE"), "Licensed under the Example License.\n")
      reading = LicenseAudit::Terms.new([{ "license" => "MIT-0", "text" => "LICENSE" }], notices:).read(["licensed under the example license"])

      assert_equal [["MIT-0", "LICENSE"]], reading.terms.map { |term| [term.license, term.path] }
      assert_nil reading.unknown
    end
  end

  # The words a ruby's notices carry are the entry's, so an entry of
  # inputs/licenses.yml that stops short drops the rest from every ruby. The
  # audit can't see that: text after an entry's words fails it only when it
  # speaks of copyright or terms, and nothing in a comment marks where an
  # explanation or a condition ends.
  def test_the_maps_explanations_and_conditions_reach_their_last_sentence
    entries = YAML.safe_load_file(LicenseAudit::MAP).fetch("terms").filter_map { |entry| entry["words"]&.split&.join(" ") }
    {
      "The algorithm here is the method described in CLISP." => "p[i]*q[i-1]-p[i-1]*q[i] = (-1)^i.",
      "No copyright is claimed," => "make under a license of your choice.",
      "You can distribute/modify this program under the same terms of ruby. As a special exception," => "without restriction.",
      "Rights for redistribution and usage in source and binary forms are granted according to the License. Warranty" => "of any kind is disclaimed.",
    }.each do |first, last|
      assert entries.any? { |words| words.start_with?(first) && words.end_with?(last) }, "no entry runs from #{first.inspect} to #{last.inspect}"
    end
  end
end
