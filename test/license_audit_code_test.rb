# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/license_audit"
require "rubygems/package"
require "stringio"
require "tmpdir"
require "yaml"

# What the source files that a ruby's components are compiled from say of
# copyright and terms, and what of it the license map doesn't account for.
class LicenseAuditCodeTest < Minitest::Test
  parallelize_me!

  MAP = {
    "terms" => [
      { "license" => "MIT", "words" => "Released under the MIT License." },
      { "license" => "Apache-2.0 OR BSD-3-Clause", "words" => "Licensed under Apache or BSD." },
      { "why" => "A wish", "carry" => true, "words" => "Freely usable, with thanks." },
    ],
    "code" => {
      "libexample" => {
        "files" => ["src/**"],
        "copied" => ["src/lib/**"],
        "except" => [
          { "files" => ["src/tests/**"], "why" => "Tests." },
          { "files" => ["src/windows.c"], "platforms" => ["x86_64-linux"], "why" => "Windows'." },
        ],
      },
      "gems" => {},
    },
  }.freeze

  SOURCES = {
    "ruby" => { "version" => "9.0.0", "file" => "ruby" },
    "libraries" => { "example" => { "version" => "1.2", "file" => "example" } },
    "rust" => { "version" => "3.4", "src" => { "file" => "example" } },
  }.freeze

  def setup
    @folder = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@folder)
  end

  # Writes an archive of +files+, by their paths under its top folder.
  def archive(name, files)
    tar = StringIO.new
    Gem::Package::TarWriter.new(tar) do |writer|
      writer.mkdir("top/src", 0o755)
      files.each { |path, text| writer.add_file_simple("top/#{path}", 0o644, text.bytesize) { |file| file.write(text) } }
    end
    File.binwrite(File.join(@folder, name), Zlib.gzip(tar.string))
  end

  def code
    LicenseAudit::Code.new(map: MAP, sources: SOURCES, notices: @folder, fetch: -> (pin) { File.join(@folder, pin.fetch("file")) })
  end

  # A component of the map: +fields+ are its entry's.
  def component(**fields)
    entry = {
"id" => "example",
"name" => "Example",
"version" => "1.2",
"license" => "MIT",
"kind" => "program",
"download" => "",
"ships" => "",
"pin" => "libraries/example",
"code" => "libexample",
}
    LicenseAudit::Component.from_map(entry.merge(fields.transform_keys(&:to_s)), -> (text) { text }, legal: -> (parts) { parts })
  end

  def credits(files, platform: "x86_64-linux", absent: [], **fields)
    archive("example", files)
    code.credits(component(**fields), platform:, absent:)
  end

  def part(path, license)
    { "paths" => [path], "license" => license }
  end

  def test_the_copyright_lines_of_the_files_that_count_are_listed_by_license
    found = credits({
      "src/a.c" => "/* Copyright 2001 Ada. Released under the MIT License. */\n/* Copyright 2001 Ada */\n",
      "src/b.c" => "/* Copyright 2002 Bo\n * Released under the MIT License. */\n",
      "src/c.c" => "/* Copyright 2003 Cy\n * Freely usable, with thanks. */\n",
      "src/tests/d.c" => "/* Copyright 2004 Di */\n",
      "src/windows.c" => "/* Copyright 2005 Ed */\n",
      "doc/f.md" => "# Copyright 2006 Flo\n",
      "src/none.c" => "int none;\n",
    })

    assert_equal({ "MIT" => ["Copyright 2001 Ada", "Copyright 2001 Ada. Released under the MIT License.", "Copyright 2002 Bo"], "A wish" => ["Copyright 2003 Cy"] }, found.copyrights)
    assert_equal ["MIT", nil], found.terms.map(&:license)
    assert_empty found.problems
  end

  # A release can move the files that a pattern lists, or publish its source
  # without them.
  def test_a_pattern_that_matches_no_file_is_a_problem
    problems = credits({ "lib/a.c" => "/* Copyright 2001 Ada */\n" }).problems

    assert_equal [["files", "src/**", "matches no file of the source of example"]], problems.map { |problem| problem.to_h.values }
  end

  def test_a_file_left_out_on_one_platform_counts_on_another
    files = { "src/windows.c" => "/* Copyright 2005 Ed */\n" }

    assert_empty credits(files).copyrights
    assert_equal({ "MIT" => ["Copyright 2005 Ed"] }, credits(files, platform: "x64-mingw-ucrt").copyrights)
  end

  def test_a_statement_with_no_terms_beside_it_is_under_the_license_of_the_part_that_holds_its_file
    files = { "src/a.c" => "/* Copyright 2001 Ada */\n", "src/other/b.c" => "/* Copyright 2002 Bo */\n" }

    assert_equal({ "MIT" => ["Copyright 2001 Ada"], "ISC" => ["Copyright 2002 Bo"] }, credits(files, legal: [part("src/other", "ISC")]).copyrights)
  end

  def test_the_files_of_a_part_this_ruby_lacks_do_not_count
    lacked = LicenseAudit::Part.from_map(part("src/other", "ISC"))

    assert_empty credits({ "src/other/b.c" => "/* Copyright 2002 Bo */\n" }, absent: [lacked]).copyrights
  end

  def test_words_nobody_listed_are_a_problem_unless_a_ruby_holds_the_file_as_it_is
    words = "/* Licensed under the Example License. */\n"
    problems = credits({ "src/a.c" => "int a;\n#{words}", "src/lib/a.rb" => words }).problems

    assert_equal [["terms", "src/a.c:2"]], problems.map { |problem| [problem.rule, problem.path] }
    assert_includes problems.first.message, "licensed under the example license"
  end

  def test_a_license_the_entry_does_not_give_is_a_problem_unless_a_part_gives_it
    files = { "src/a.c" => "/* Released under the MIT License. */\n" }

    assert_equal ["is under MIT, which the entry example doesn't give it"], credits(files, license: "Zlib").problems.map(&:message)
    assert_empty credits(files, license: "Zlib", legal: [part("src/a.c", "MIT")]).problems
    assert_equal ["license"], credits(files, license: "Zlib", legal: [part("src/b.c", "MIT")]).problems.map(&:rule)
  end

  def test_a_choice_of_licenses_needs_only_one_of_them_in_the_entry
    files = { "src/a.c" => "/* Licensed under Apache or BSD. */\n" }

    assert_empty credits(files, license: "BSD-3-Clause AND MIT").problems
    assert_equal 1, credits(files, license: "MIT").problems.size
  end

  def test_an_entry_of_another_version_than_its_pins_is_a_problem
    assert_equal [["pin", "libraries/example", "is version 1.2, and the entry example is version 1.20"]], credits({ "src/a.c" => "" }, version: "1.20").problems.map { |problem| problem.to_h.values }
    assert_empty credits({ "src/a.c" => "" }, version: "1.2 (abcdef)").problems
    assert_empty credits({ "src/a.c" => "" }, version: "3.4", pin: "rust/src").problems
  end

  def test_a_component_whose_files_the_map_does_not_give_has_no_credits
    assert_nil code.credits(component(code: nil, pin: nil), platform: "x86_64-linux")
  end

  # A bundled gem's files are in Ruby's source, under the gem's name.
  def test_a_bundled_gem_is_read_from_its_folder_of_rubys_source
    archive("ruby", { ".bundle/gems/a-1.0/ext/a.c" => "/* Copyright 2001 Ada */\n", ".bundle/gems/b-1.0/ext/b.c" => "/* Copyright 2002 Bo */\n" })
    gem = component(pin: nil, code: nil).with(gem_dir: "lib/ruby/gems/9.0.0/gems/a-1.0", version: "1.0")

    found = code.credits(gem, platform: "x86_64-linux")

    assert_equal({ "MIT" => ["Copyright 2001 Ada"] }, found.copyrights)
    assert_empty found.problems
  end

  # Each entry of this repository's map that says where its code is names a
  # pin and a table that are there, and the words of each license that
  # source files give name one the policy knows.
  def test_the_license_map_gives_each_pins_code_and_the_license_of_each_terms_words
    map = YAML.safe_load_file(LicenseAudit::MAP)
    sources = YAML.safe_load_file(LicenseAudit::SOURCES)
    read = map.fetch("components").select { |entry| entry.key?("code") }

    refute_empty read
    read.each do |entry|
      assert_includes map.fetch("code"), entry.fetch("code")
      assert_match(/\A\h{64}\z/, sources.dig(*entry.fetch("pin").split("/"), "sha256"), entry.fetch("id"))
    end
    map.fetch("terms").each do |term|
      assert_equal 1, term.slice("license", "why").size, term.inspect
      refute_equal :forbidden, LicenseAudit.category(term["license"]), term.inspect if term["license"]
    end
    map.fetch("code").each_value { |table| table.fetch("except", []).each { |each| refute_empty each.fetch("why") } }
  end
end
