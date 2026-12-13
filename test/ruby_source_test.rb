# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/ruby_source_tarball"
require_relative "../tasks/ruby_source"

class RubySourceTest < Minitest::Test
  # Ruby's LEGAL is UTF-8 and holds non-ASCII names, whatever the
  # default external encoding of the build that reads it.
  def test_the_legal_is_the_one_at_the_top_of_the_tarball_as_utf8
    Dir.mktmpdir do |folder|
      RubySourceTarball.write(folder, { "LEGAL" => RubySourceTarball::LEGAL, "ext/json/LEGAL" => "another\n" })

      legal = RubySource.legal(File.join(folder, "ruby.tar.gz"))

      assert_equal RubySourceTarball::LEGAL, legal
      assert_equal Encoding::UTF_8, legal.encoding
    end
  end

  def test_a_tarball_without_a_legal_is_refused
    Dir.mktmpdir do |folder|
      RubySourceTarball.write(folder, { "COPYING" => "Ruby's license\n" })

      error = assert_raises(RubySource::Error) { RubySource.legal(File.join(folder, "ruby.tar.gz")) }
      assert_includes error.message, "holds no LEGAL"
    end
  end

  # A path Ruby's LEGAL lists names a file, every file under a folder,
  # or every file a glob matches, with LEGAL's \\@ for an @.
  def test_the_tarballs_files_are_found_by_the_paths_legal_lists
    Dir.mktmpdir do |folder|
      files = %w[regcomp.c coroutine/amd64/Context.S coroutine/arm64/Context.S tool/lib/test/unit.rb enc/trans/JIS/JISX0208@1990%UCS.src coroutines.c]
      RubySourceTarball.write(folder, files.to_h { |name| [name, "#{name}\n"] })
      tarball = RubySource::Tarball.new(File.join(folder, "ruby.tar.gz"))

      assert_equal %w[regcomp.c], tarball.listed("regcomp.c")
      assert_equal %w[coroutine/amd64/Context.S coroutine/arm64/Context.S], tarball.listed("coroutine")
      assert_equal %w[tool/lib/test/unit.rb], tarball.listed("tool/lib/test/*")
      assert_equal %w[enc/trans/JIS/JISX0208@1990%UCS.src], tarball.listed("enc/trans/JIS/JISX0208\\@1990%UCS.src")
      assert_empty tarball.listed("lib/rubygems/vendor/molinillo")
    end
  end
end
