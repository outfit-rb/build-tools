# frozen_string_literal: true

require_relative "test_helper"
require "outfit/ruby_contents"

# What Outfit::RubyContents reads from a ruby archive.
class RubyContentsTest < Minitest::Test
  RBCONFIG = <<~RUBY
    CONFIG["MAJOR"] = "4"
    CONFIG["MINOR"] = "1"
    CONFIG["TEENY"] = "0"
    CONFIG["PATCHLEVEL"] = "-1"
    CONFIG["arch"] = "x64-mingw-ucrt"
    CONFIG["ENABLE_SHARED"] = "yes"
  RUBY

  # A Windows ruby archive whose top folder holds +files+, each path
  # with its text, and returns its path.
  def windows_ruby(dir, files)
    top = File.join(dir, "ruby-x86_64_windows")
    {
      "lib/ruby/gems/4.1.0+8/specifications/default/csv-3.3.5.gemspec" => "",
      "lib/ruby/4.1.0+8/x64-mingw-ucrt/rbconfig.rb" => RBCONFIG,
      **files,
    }.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(top, path)))
      File.binwrite(File.join(top, path), text)
    end
    Outfit::Archive.pack(top, to: File.join(dir, "ruby-4.1.0.x86_64_windows.tar.gz"))
  end

  # ruby.exe, and a program beside it in bin that embeds Ruby's DLL, find
  # an extension's DLLs in bin, the program's folder. Windows doesn't
  # look in bin's subfolders, or beside the extension in Ruby's
  # architecture folder.
  def test_a_windows_rubys_libraries_are_the_dlls_in_its_bin
    Dir.mktmpdir do |dir|
      ruby = windows_ruby(dir, {
        "bin/ruby.exe" => "MZ",
        "bin/x64-ucrt-ruby410.dll" => "MZ",
        "bin/libz-1.dll" => "MZ",
        "bin/libffi-8.dll" => "MZ",
        "bin/ruby_builtin_dlls/libgmp-10.dll" => "MZ",
        "lib/ruby/4.1.0+8/x64-mingw-ucrt/zlib.so" => "MZ",
      })

      assert_equal %w[libffi-8.dll libz-1.dll x64-ucrt-ruby410.dll], Outfit::RubyContents.read(ruby).libraries
    end
  end
end
