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
end
