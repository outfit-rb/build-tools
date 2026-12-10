# frozen_string_literal: true

require "digest"
require "rubygems/package"
require "stringio"

# An MSYS2 package database's tar, as zstd unpacks one: a folder for
# each package, whose desc file lists its fields as pacman writes them.
module Msys2Databases
  # The tar of the packages +described+ gives, each a hash with :name,
  # :version, and optionally :base, :depends, :provides, :arch, and
  # :sha256.
  def self.tar(*described)
    tar = StringIO.new(+"".b)
    writer = Gem::Package::TarWriter.new(tar)
    described.each do |package|
      desc = desc(**package)
      writer.add_file_simple("#{package.fetch(:name)}-#{package.fetch(:version)}/desc", 0o644, desc.bytesize) { |io| io.write(desc) }
    end
    writer.close
    tar.string
  end

  def self.desc(name:, version:, base: name, depends: [], provides: [], arch: "any", sha256: Digest::SHA256.hexdigest(name + version))
    fields = {
"FILENAME" => ["#{name}-#{version}-#{arch}.pkg.tar.zst"],
"NAME" => [name],
"BASE" => [base],
"VERSION" => [version],
"SHA256SUM" => [sha256],
"DEPENDS" => depends,
"PROVIDES" => provides,
}
    fields.reject { |_, values| values.empty? }.map { |key, values| "%#{key}%\n#{values.join("\n")}\n" }.join("\n")
  end
end
