# frozen_string_literal: true

require "zlib"

# Zip archives for the tests, as the bytes of a file that unzip reads.
# A computer that bin/setup set up has no zip command on Windows, and
# Ruby's standard library reads and writes gzip and tar but not zip, so
# this writes the format's simplest form, each entry stored without
# compression, which a test has no reason to shrink.
module ZipArchive
  # Version 2.0, which stored entries need.
  VERSION = 20

  # 1980-01-01 00:00, the earliest date a zip archive can hold.
  DOS_TIME = 0
  DOS_DATE = 0x21

  # The bytes of a zip archive that holds +entries+, a hash of each
  # entry's name to its bytes.
  def self.bytes(entries)
    body = +"".b
    directory = +"".b
    entries.each do |name, content|
      sizes = [Zlib.crc32(content), content.bytesize, content.bytesize, name.bytesize, 0].pack("VVVvv")
      directory << [0x02014b50, VERSION, VERSION, 0, 0, DOS_TIME, DOS_DATE].pack("Vvvvvvv") \
        << sizes << [0, 0, 0, 0, body.bytesize].pack("vvvVV") << name.b
      body << [0x04034b50, VERSION, 0, 0, DOS_TIME, DOS_DATE].pack("Vvvvvv") << sizes << name.b << content.b
    end
    start = body.bytesize
    body << directory << [0x06054b50, 0, 0, entries.size, entries.size, directory.bytesize, start, 0].pack("VvvvvVVv")
  end
end
