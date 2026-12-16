# frozen_string_literal: true

require_relative "test_helper"
require "rubygems/package"
require_relative "../tasks/ruby_builder"

# RubyBuilder::GemRepack on a gem written by hand, whose data holds a
# folder entry as a tar made by another tool may.
class RubyBuilderGemRepackTest < Minitest::Test
  def tar
    io = StringIO.new(+"".b)
    Gem::Package::TarWriter.new(io) { |writer| yield writer }
    io.string
  end

  def add(writer, name, bytes)
    writer.add_file_simple(name, 0o444, bytes.bytesize) { |file| file.write(bytes) }
  end

  def write_gem(path)
    data = tar do |writer|
      writer.mkdir("lib", 0o755)
      writer.add_file_simple("lib/kept.rb", 0o644, 3) { |file| file.write("k=1") }
      writer.add_file_simple("lib/dropped/gone.rb", 0o644, 3) { |file| file.write("g=1") }
    end
    spec = Gem::Specification.new do |s|
      s.name = "sample"
      s.version = "1.0.0"
      s.summary = "A sample"
      s.authors = ["Someone"]
      s.files = %w[lib/kept.rb lib/dropped/gone.rb]
    end
    data_gz = Zlib.gzip(data)
    metadata_gz = Zlib.gzip(spec.to_yaml)
    checksums = { "SHA256" => { "metadata.gz" => Digest::SHA256.hexdigest(metadata_gz), "data.tar.gz" => Digest::SHA256.hexdigest(data_gz) } }
    File.binwrite(path, tar do |writer|
      add(writer, "data.tar.gz", data_gz)
      add(writer, "metadata.gz", metadata_gz)
      add(writer, "checksums.yaml.gz", Zlib.gzip(checksums.to_yaml))
    end)
  end

  def test_a_gem_without_the_files_under_a_folder_lists_and_holds_none_of_them_and_still_verifies
    Dir.mktmpdir do |dir|
      path = File.join(dir, "sample-1.0.0.gem")
      write_gem(path)

      RubyBuilder::GemRepack.repack(path, "lib/dropped")

      package = Gem::Package.new(path)
      assert_equal %w[lib/kept.rb], package.spec.files
      assert_equal %w[lib/kept.rb], package.contents
      assert package.verify
    end
  end
end
