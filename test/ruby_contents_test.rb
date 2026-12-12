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

  RBCONFIG_LINUX = <<~RUBY
    CONFIG["MAJOR"] = "4"
    CONFIG["MINOR"] = "1"
    CONFIG["TEENY"] = "0"
    CONFIG["PATCHLEVEL"] = "0"
    CONFIG["arch"] = "x86_64-linux"
    CONFIG["ENABLE_SHARED"] = "no"
  RUBY

  GEMSPEC = "lib/ruby/gems/4.1.0+8/specifications/default/csv-3.3.5.gemspec"

  # A ruby archive whose top folder +top+ holds +files+, each path with
  # its text, and returns the archive's path.
  def pack(dir, files, top: "ruby-x86_64_linux")
    folder = File.join(dir, top)
    files.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(folder, path)))
      File.binwrite(File.join(folder, path), text)
    end
    Outfit::Archive.pack(folder, to: File.join(dir, "#{top}.tar.gz"))
  end

  # A Linux ruby's files, with +files+ among them.
  def linux_ruby(dir, files = {})
    pack(dir, { GEMSPEC => "", "lib/ruby/4.1.0+8/x86_64-linux/rbconfig.rb" => RBCONFIG_LINUX, **files })
  end

  def test_a_ruby_says_its_version_architecture_gems_and_where_its_gems_are
    Dir.mktmpdir do |dir|
      contents = Outfit::RubyContents.read(linux_ruby(dir, { "lib/ruby/gems/4.1.0+8/specifications/json-2.9.0.gemspec" => "" }))

      assert_equal ["4.1.0", "0", "x86_64-linux", "lib/ruby/gems/4.1.0+8", %w[csv-3.3.5 json-2.9.0]], [contents.ruby_version, contents.patchlevel, contents.arch, contents.gem_dir, contents.gems]
      assert_equal "bin", contents.bin_dir
      assert_equal File.join(dir, "ruby-x86_64_linux.tar.gz"), contents.path
    end
  end

  # A ruby built without a shared libruby gets an extension API of its
  # own, since a gem's compiled extension links to libruby or does not.
  def test_a_ruby_that_is_not_shared_says_its_extension_api_is_static
    Dir.mktmpdir do |dir|
      assert_equal "4.1.0+8-static", Outfit::RubyContents.read(linux_ruby(dir)).extension_api
      assert_equal "4.1.0+8", Outfit::RubyContents.read(windows_ruby(dir, {})).extension_api
    end
  end

  def test_a_ruby_says_the_libraries_it_ships_whatever_their_folder_and_each_once
    Dir.mktmpdir do |dir|
      ruby = linux_ruby(dir, {
        "lib/libruby.so.4.1.0" => "",
        "lib/ruby/4.1.0+8/x86_64-linux/zlib.so" => "",
        "lib/libcrypt.so.2" => "",
        "lib/ruby/gems/4.1.0+8/extensions/zlib.so" => "",
        "lib/libyaml.dylib" => "",
        "lib/ruby/4.1.0+8/readme.txt" => "",
      })

      assert_equal %w[libcrypt.so.2 libruby.so.4.1.0 libyaml.dylib zlib.so], Outfit::RubyContents.read(ruby).libraries
    end
  end

  def test_a_ruby_lists_its_plugins_and_what_is_in_its_bin_folder
    Dir.mktmpdir do |dir|
      ruby = linux_ruby(dir, {
        "lib/ruby/gems/4.1.0+8/plugins/outdated_plugin.rb" => "",
        "lib/ruby/gems/4.1.0+8/plugins/notes.txt" => "",
        "bin/ruby" => "",
        "bin/irb" => "",
        "bin/nested/tool" => "",
        "lib/other" => "",
      })
      contents = Outfit::RubyContents.read(ruby)

      assert_equal %w[lib/ruby/gems/4.1.0+8/plugins/outdated_plugin.rb], contents.plugins
      assert_equal %w[bin/irb bin/nested/tool bin/ruby], contents.binaries
    end
  end

  def test_a_ruby_that_is_a_preview_or_a_development_build_says_so_in_its_version
    {
      "ruby 4.1.0dev (2026-12-01T10:00:00Z master abcdef) +PRISM [x86_64-linux]\n" => "4.1.0.dev",
      "ruby 4.1.0preview2 (2026-12-01 master abcdef) [x86_64-linux]\n" => "4.1.0.preview2",
      "ruby 4.1.0 (2026-12-25 revision abcdef) [x86_64-linux]\n" => "4.1.0",
    }.each do |description, version|
      Dir.mktmpdir do |dir|
        ruby = pack(dir, {
GEMSPEC => "",
"lib/ruby/4.1.0+8/x86_64-linux/rbconfig.rb" => RBCONFIG_LINUX.sub('"PATCHLEVEL"] = "0"', '"PATCHLEVEL"] = "-1"'),
Outfit::RubyContents::DESCRIPTION => description,
})

        assert_equal version, Outfit::RubyContents.read(ruby).ruby_version, description
      end
    end
  end

  def test_a_release_is_its_version_whatever_its_description_says
    Dir.mktmpdir do |dir|
      ruby = linux_ruby(dir, { Outfit::RubyContents::DESCRIPTION => "ruby 4.1.0dev (2026-12-01 master abcdef) [x86_64-linux]\n" })

      assert_equal "4.1.0", Outfit::RubyContents.read(ruby).ruby_version
    end
  end

  # A ruby unpacks into a folder in an app's, so what it holds starts
  # below +under+, and nothing outside it is the ruby's.
  def test_a_ruby_in_a_folder_of_the_archive_is_read_from_that_folder_alone
    Dir.mktmpdir do |dir|
      ruby = pack(dir, {
        "ruby/#{GEMSPEC}" => "",
        "ruby/lib/ruby/4.1.0+8/x86_64-linux/rbconfig.rb" => RBCONFIG_LINUX,
        "ruby/lib/libruby.so.4.1.0" => "",
        "ruby/bin/ruby" => "",
        "other/lib/libother.so" => "",
        "other/lib/ruby/gems/4.1.0+8/plugins/other_plugin.rb" => "",
        "other/bin/other" => "",
      }, top: "app-x86_64-linux")
      contents = Outfit::RubyContents.read(ruby, under: "ruby/")

      assert_equal %w[libruby.so.4.1.0], contents.libraries
      assert_empty contents.plugins
      assert_equal %w[bin/ruby], contents.binaries
      assert_equal "lib/ruby/gems/4.1.0+8", contents.gem_dir
    end
  end

  def test_an_archive_with_no_gem_folder_is_not_one_of_outfits_rubies
    Dir.mktmpdir do |dir|
      ruby = pack(dir, { "lib/ruby/4.1.0+8/x86_64-linux/rbconfig.rb" => RBCONFIG_LINUX })
      error = assert_raises(Outfit::Error) { Outfit::RubyContents.read(ruby) }

      assert_equal "#{ruby} is not one of Outfit's rubies: it holds no one gem folder ()", error.message
    end
  end

  def test_an_archive_with_two_gem_folders_is_not_one_of_outfits_rubies
    Dir.mktmpdir do |dir|
      ruby = linux_ruby(dir, { "lib/ruby/gems/4.2.0+0/specifications/default/csv-3.3.5.gemspec" => "" })
      error = assert_raises(Outfit::Error) { Outfit::RubyContents.read(ruby) }

      assert_match(%r{\A#{Regexp.escape(ruby)} is not one of Outfit's rubies: it holds no one gem folder \(lib/ruby/gems/4\.[12]\.0\+[08], lib/ruby/gems/4\.[12]\.0\+[08]\)\z}, error.message)
      assert_includes error.message, "lib/ruby/gems/4.1.0+8"
      assert_includes error.message, "lib/ruby/gems/4.2.0+0"
    end
  end

  def test_an_archive_with_no_rbconfig_is_not_one_of_outfits_rubies
    Dir.mktmpdir do |dir|
      ruby = pack(dir, { GEMSPEC => "" })
      error = assert_raises(Outfit::Error) { Outfit::RubyContents.read(ruby) }

      assert_equal "#{ruby} is not one of Outfit's rubies: it holds no rbconfig.rb", error.message
    end
  end

  def test_an_archive_whose_rbconfig_names_no_version_is_not_one_of_outfits_rubies
    Dir.mktmpdir do |dir|
      ruby = pack(dir, { GEMSPEC => "", "lib/ruby/4.1.0+8/x86_64-linux/rbconfig.rb" => RBCONFIG_LINUX.sub(/^CONFIG\["TEENY"\].*\n/, "") })
      error = assert_raises(Outfit::Error) { Outfit::RubyContents.read(ruby) }

      assert_equal "#{ruby} is not one of Outfit's rubies: it holds no rbconfig.rb", error.message
    end
  end

  def test_an_archive_whose_rbconfig_names_no_arch_is_not_one_of_outfits_rubies
    Dir.mktmpdir do |dir|
      ruby = pack(dir, { GEMSPEC => "", "lib/ruby/4.1.0+8/x86_64-linux/rbconfig.rb" => RBCONFIG_LINUX.sub(/^CONFIG\["arch"\].*\n/, "") })
      error = assert_raises(Outfit::Error) { Outfit::RubyContents.read(ruby) }

      assert_equal "#{ruby} is not one of Outfit's rubies: its rbconfig.rb names no arch", error.message
    end
  end

  def test_a_tool_a_ruby_ships_is_written_where_it_is_asked_and_made_executable
    Dir.mktmpdir do |dir|
      contents = Outfit::RubyContents.read(linux_ruby(dir, { "tools/outfit-check" => "#!/bin/sh\necho checked\n" }))
      target = contents.tool("outfit-check", into: dir)

      assert_equal File.join(dir, "outfit-check"), target
      assert_equal "#!/bin/sh\necho checked\n", File.binread(target)
      # Windows runs a file by its extension, not by a mode.
      assert_predicate File.stat(target), :executable? unless Gem.win_platform?
    end
  end

  def test_a_tool_a_ruby_does_not_ship_is_nil
    Dir.mktmpdir do |dir|
      assert_nil Outfit::RubyContents.read(linux_ruby(dir, { "tools/other" => "" })).tool("outfit-check", into: dir)
      refute File.exist?(File.join(dir, "outfit-check"))
    end
  end
end
