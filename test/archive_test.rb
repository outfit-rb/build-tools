# frozen_string_literal: true

require "zlib"
require_relative "test_helper"
require "outfit/archive"

# How Outfit::Archive packs a folder and reads an archive, with this
# computer's own tar. Windows' way of running a tar differs from the
# others in where the tar is and in how it takes the archive, so a
# computer that is not Windows can run both ways, with its own tar.
class ArchiveTest < Minitest::Test
  # This computer's tar, taking the archive each way a tar can be given
  # one: as a path, as everywhere but Windows, and on its standard
  # input, as Windows' tar.exe must be.
  def tars
    native = Outfit::Archive::Tar.local.command
    [Outfit::Archive::Tar.new(command: native, stdin: false), Outfit::Archive::Tar.new(command: native, stdin: true)]
  end

  # A folder named "ruby" in +dir+ that holds a file and a folder with
  # one, and returns +dir+.
  def folder_in(dir)
    folder = File.join(dir, "ruby")
    FileUtils.mkdir_p(File.join(folder, "bin"))
    File.binwrite(File.join(folder, "README"), "read me\n")
    File.binwrite(File.join(folder, "bin", "ruby"), "\x00binary\xFF".b)
    dir
  end

  # An uncompressed tar of the folder "ruby" in +dir+, which every tar
  # reads from its standard input: only bsdtar, which macOS and Windows
  # have, can unzip an archive that way.
  def plain_tar_of(dir)
    Outfit::Command.run(Outfit::Archive::Tar.local.command, "-cf", "ruby.tar", "ruby", chdir: dir, install: "Install tar.")
    File.join(dir, "ruby.tar")
  end

  # The names and ids of the owner that the first entry of the gzipped
  # tar +archive+ records: the user id at byte 108 and the group id at
  # 116, in octal, and the user name at 265 and the group name at 297.
  def owner_of(archive)
    header = Zlib::GzipReader.open(archive) { |gzip| gzip.read(512) }.b

    [header.byteslice(108, 8).to_i(8), header.byteslice(116, 8).to_i(8), header.byteslice(265, 32).delete("\0"), header.byteslice(297, 32).delete("\0")]
  end

  def test_the_tar_of_a_computer_that_is_not_windows_is_the_one_on_the_path_that_takes_a_path
    assert_equal Outfit::Archive::Tar.new(command: "tar", stdin: false), Outfit::Archive::Tar.local(windows: false)
  end

  def test_the_tar_of_windows_is_the_one_in_system32_that_takes_standard_input
    tar = Outfit::Archive::Tar.local(windows: true, env: { "SystemRoot" => "D:\\Windows" })

    assert_equal Outfit::Archive::Tar.new(command: File.join("D:\\Windows", "System32", "tar.exe"), stdin: true), tar
  end

  def test_the_tar_of_windows_looks_in_the_usual_folder_when_the_environment_names_none
    assert_equal File.join("C:\\Windows", "System32", "tar.exe"), Outfit::Archive::Tar.local(windows: true, env: {}).command
  end

  def test_the_tar_of_this_computer_is_the_one_of_its_system
    assert_equal Outfit::Archive::Tar.local(windows: Gem.win_platform?), Outfit::Archive::Tar.local
  end

  def test_a_packed_folder_unpacks_into_a_folder_of_its_name
    Dir.mktmpdir do |dir|
      archive = Outfit::Archive.pack(File.join(folder_in(dir), "ruby"), to: File.join(dir, "ruby.tar.gz"))
      into = Outfit::Archive.unpack(archive, into: File.join(dir, "out", "here"))

      assert_equal File.join(dir, "ruby.tar.gz"), archive
      assert_equal File.join(dir, "out", "here"), into
      assert_equal "read me\n", File.read(File.join(into, "ruby", "README"))
      assert_equal "\x00binary\xFF".b, File.binread(File.join(into, "ruby", "bin", "ruby"))
    end
  end

  def test_an_archive_beside_its_folder_and_one_elsewhere_both_hold_the_folder_under_its_name
    Dir.mktmpdir do |dir|
      folder = File.join(folder_in(dir), "ruby")
      FileUtils.mkdir_p(File.join(dir, "far"))
      beside = Outfit::Archive.pack(folder, to: File.join(dir, "beside.tar.gz"))
      elsewhere = Outfit::Archive.pack(folder, to: File.join(dir, "far", "elsewhere.tar.gz"))

      assert_equal %w[ruby/ ruby/README ruby/bin/ ruby/bin/ruby], Outfit::Archive.names(beside).sort
      assert_equal Outfit::Archive.names(beside).sort, Outfit::Archive.names(elsewhere).sort
    end
  end

  # Another name for the file at +to+, such as a cache keeps, must not
  # change when a build packs there again.
  def test_packing_replaces_an_archive_that_is_already_there_rather_than_writing_through_it
    Dir.mktmpdir do |dir|
      cached = File.join(dir, "cached.tar.gz")
      archive = File.join(dir, "ruby.tar.gz")
      File.write(cached, "not an archive")
      File.link(cached, archive)
      Outfit::Archive.pack(File.join(folder_in(dir), "ruby"), to: archive)

      assert_equal "not an archive", File.read(cached)
      assert_includes Outfit::Archive.names(archive), "ruby/README"
    end
  end

  def test_an_archive_records_a_neutral_owner
    Dir.mktmpdir do |dir|
      archive = Outfit::Archive.pack(File.join(folder_in(dir), "ruby"), to: File.join(dir, "ruby.tar.gz"))

      assert_equal [0, 0, "", ""], owner_of(archive)
    end
  end

  def test_packing_a_folder_that_is_not_there_raises_with_tars_own_words
    Dir.mktmpdir do |dir|
      error = assert_raises(Outfit::Error) { Outfit::Archive.pack(File.join(dir, "missing"), to: File.join(dir, "missing.tar.gz")) }

      assert_match(/\Atar(\.exe)? failed/, error.message)
    end
  end

  def test_the_owner_options_of_gnu_tar_are_its_own
    assert_equal ["--owner=0", "--group=0", "--numeric-owner"], Outfit::Archive.neutral_owner("tar (GNU tar) 1.35\nCopyright (C) 2023 Free Software Foundation, Inc.\n")
  end

  def test_the_owner_options_of_bsdtar_are_its_own
    assert_equal ["--uid", "0", "--gid", "0", "--numeric-owner"], Outfit::Archive.neutral_owner("bsdtar 3.7.4 - libarchive 3.7.4 zlib/1.2.12 liblzma/5.4.3\n")
  end

  def test_unpacking_only_some_paths_leaves_the_rest_in_the_archive
    tars.each do |tar|
      Dir.mktmpdir do |dir|
        into = Outfit::Archive.unpack(plain_tar_of(folder_in(dir)), into: File.join(dir, "out"), only: ["ruby/bin"], tar:)

        assert_equal ["ruby/bin/ruby"], Dir.glob("**/*", base: into).reject { |name| File.directory?(File.join(into, name)) }, tar.inspect
      end
    end
  end

  def test_unpacking_what_is_not_an_archive_raises_with_tars_own_words
    tars.each do |tar|
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "bad.tar"), "not an archive")

        error = assert_raises(Outfit::Error) { Outfit::Archive.unpack(File.join(dir, "bad.tar"), into: File.join(dir, "out"), tar:) }

        assert_match(/\Atar(\.exe)? failed/, error.message, tar.inspect)
      end
    end
  end

  def test_names_lists_each_entry_by_path_with_a_slash_at_the_end_of_a_folders
    tars.each do |tar|
      Dir.mktmpdir do |dir|
        names = Outfit::Archive.names(plain_tar_of(folder_in(dir)), tar:)

        assert_equal %w[ruby/ ruby/README ruby/bin/ ruby/bin/ruby], names.sort, tar.inspect
        assert_equal Encoding::UTF_8, names.first.encoding, tar.inspect
      end
    end
  end

  def test_read_gives_a_files_bytes
    tars.each do |tar|
      Dir.mktmpdir do |dir|
        assert_equal "\x00binary\xFF".b, Outfit::Archive.read(plain_tar_of(folder_in(dir)), "ruby/bin/ruby", tar:), tar.inspect
      end
    end
  end

  def test_read_of_a_file_that_is_not_in_the_archive_raises_with_tars_own_words
    tars.each do |tar|
      Dir.mktmpdir do |dir|
        error = assert_raises(Outfit::Error) { Outfit::Archive.read(plain_tar_of(folder_in(dir)), "ruby/nothing", tar:) }

        assert_match(/\Atar(\.exe)? failed/, error.message, tar.inspect)
      end
    end
  end
end
