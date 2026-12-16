# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/msys2_databases"
require_relative "../tasks/pin_watch"

# How the MSYS2 set reads a package database, whose bytes the watch
# gets from zstd: the packages it takes from them and the errors it
# raises for a database it can't read.
class PinWatchMsys2SetTest < Minitest::Test
  URL = "https://repo.msys2.org/mingw/ucrt64/ucrt64.db"
  PATH = "mingw/ucrt64/mingw-w64-ucrt-x86_64-widget-9.1-2-any.pkg.tar.zst"
  PINS = { "version" => "2026-12-05", "x64-mingw-ucrt" => { PATH => {} } }.freeze

  def newest(database)
    PinWatch::Msys2Set.new(databases: { "mingw/ucrt64" => URL }, mirror: "https://repo.msys2.org").newest(PINS) { database }
  end

  # pacman writes each package's folder with more files than desc, and
  # only desc names the package.
  def test_a_file_of_a_packages_folder_other_than_desc_is_not_a_package
    database = StringIO.new(+"".b)
    writer = Gem::Package::TarWriter.new(database)
    desc = Msys2Databases.desc(name: "mingw-w64-ucrt-x86_64-widget", version: "9.1-2")
    writer.add_file_simple("mingw-w64-ucrt-x86_64-widget-9.1-2/desc", 0o644, desc.bytesize) { |io| io.write(desc) }
    writer.add_file_simple("mingw-w64-ucrt-x86_64-widget-9.1-2/files", 0o644, 7) { |io| io.write("%FILES%") }
    writer.close

    assert_equal [PATH], newest(database.string).fetch("x64-mingw-ucrt").keys
  end

  def test_a_database_that_describes_no_package_is_an_error
    error = assert_raises(PinWatch::Error) { newest(Msys2Databases.tar) }

    assert_equal "#{URL} describes no package", error.message
  end

  def test_bytes_that_are_no_tar_are_no_database
    error = assert_raises(PinWatch::Error) { newest("garbage" * 100) }

    assert_match(/\A#{Regexp.escape(URL)} is no MSYS2 database: /, error.message)
  end
end
