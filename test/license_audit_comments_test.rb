# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/license_audit"

# The comments of source files that speak of copyright or terms.
class LicenseAuditCommentsTest < Minitest::Test
  def comments(name, text)
    LicenseAudit::Comments.in(name, text).map { |comment| [comment.line, comment.lines.join(" ").split.join(" ")] }
  end

  # Each language's marks start a comment, and none of them is in its words.
  def test_a_comment_is_read_in_each_language_a_rubys_code_is_written_in
    {
      "a.c" => "/*\n * Copyright 2001 Ada\n */\nint a;\n",
      "a.S" => "##\n## Copyright 2001 Ada\n##\n.text\n",
      "a.rs" => "//! Copyright 2001 Ada\nfn a() {}\n",
      "a.rb" => "=begin\nCopyright 2001 Ada\n=end\nputs 1\n",
      "a.asm" => "; Copyright 2001 Ada\n",
      "a.m4" => "dnl Copyright 2001 Ada\n",
    }.each { |name, text| assert_equal ["Copyright 2001 Ada"], comments(name, text).map(&:last), name }
  end

  def test_a_comment_that_speaks_of_neither_copyright_nor_terms_is_left_out
    assert_empty comments("a.c", "/* Adds two numbers. */\nint a;\n")
    assert_empty comments("a.rb", "# The licenses of a gem, as its author lists them.\n")
    assert_empty comments("a.c", "/* The section's reserved words, in terms of the parser. */\n")
  end

  # The GPL of Bison's skeleton and the exception to it are two comments.
  def test_comments_with_only_blank_lines_between_them_are_one
    assert_equal [[2, "Copyright 2001 Ada As a special exception, freely usable."]],
      comments("a.c", "int a;\n/* Copyright 2001 Ada */\n\n/* As a special exception,\n   freely usable. */\nint b;\n")
    assert_equal 2, comments("a.c", "/* Copyright 2001 Ada */\nint a;\n/* Copyright 2002 Bo */\n").size
  end

  def test_a_comment_beside_code_is_one_of_its_own
    assert_equal [[1, "License: Ruby's"]], comments("a.c", "int a; /* License: Ruby's */\n")
    assert_equal [[1, "Copyright 2001 Ada"]], comments("a.c", "int a; // Copyright 2001 Ada\n")
  end

  def test_what_cs_preprocessor_reads_is_no_comment
    assert_empty comments("a.h", "#define COPYRIGHT 1\n#include \"license.h\"\n")
  end

  def test_a_comment_that_never_ends_goes_on_to_the_files_last_line
    assert_equal [[1, "Copyright 2001 Ada and others"]], comments("a.c", "/* Copyright 2001 Ada\n and others")
  end

  def test_a_file_that_is_a_license_is_one_comment
    assert_equal [[1, "Copyright 2001 Ada Permission is hereby granted"]], comments("vendor/a/LICENSE-MIT", "Copyright 2001 Ada\n\nPermission is hereby granted\n")
    assert_empty comments("lib/licenses.rb", "COPYRIGHT = 1\n")
  end

  # Ruby's source has files in Latin-1, and some with DOS line endings.
  def test_a_file_is_read_whatever_its_encoding_and_line_endings
    assert_equal [[1, "Copyright 2001 Käsper"]], comments("a.c", "/* Copyright 2001 K\xE4sper */\r\n".b)
    assert_equal [[1, "© 2015 Unicode"]], comments("a.src", "# © 2015 Unicode\n".b)
  end

  def test_a_file_that_is_no_text_has_no_comments
    assert_empty comments("a.o", "\0\0/* Copyright 2001 Ada */")
  end
end
