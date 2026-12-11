# frozen_string_literal: true

require "tmpdir"
require_relative "error"

module Outfit
  class Binary < Data.define(:format, :needed, :rpaths, :assemblies, :macos_minimum, :macos_sdk, :glibc_minimum, :subsystem, :soname, :architectures)
    ELF_MACHINES = { 3 => "i386", 40 => "arm", 62 => "x86_64", 183 => "aarch64" }.freeze

    MAGICS = {
      elf: ["\x7FELF".b],
      archive: ["!<arch>\n".b],
      macho: [[0xCF, 0xFA, 0xED, 0xFE], [0xCE, 0xFA, 0xED, 0xFE], [0xCA, 0xFE, 0xBA, 0xBE]].map { |bytes| bytes.pack("C*") },
      pe: ["MZ".b],
    }.freeze

    ASSEMBLY = /<dependentAssembly>\s*<assemblyIdentity[^>]*name="([^"]+)"/m

    def self.format_of(bytes)
      bytes = bytes.b
      MAGICS.find { |_, magics| magics.any? { |magic| bytes.start_with?(magic) } }&.first
    end

    def self.read(paths, readers:)
      formats = {} # : Hash[String, Symbol]
      paths.each do |path|
        next if File.symlink?(path) || !File.file?(path)

        format = format_of(File.binread(path, 8).to_s)
        formats[path] = format if format
      end
      binaries = formats.select { |_, format| format == :archive }.transform_values { archive }
      formats.reject { |_, format| format == :archive }.keys.group_by { |path| formats.fetch(path) }.each do |format, found|
        readers.read(format, found).each { |path, binary| binaries[path] = with_machine(path, with_assemblies(path, binary)) }
      end
      paths.filter_map { |path| (binary = binaries[path]) && [path, binary] }.to_h
    end

    def self.parse(files, readers:)
      compiled = files.select { |_, bytes| format_of(bytes.byteslice(0, 8).to_s) }
      return {} if compiled.empty?

      Dir.mktmpdir("outfit-binary") do |dir|
        names = compiled.keys.each_with_index.to_h { |name, index| [File.join(dir, index.to_s), name] }
        names.each { |path, name| File.binwrite(path, compiled.fetch(name)) }
        read(names.keys, readers:).transform_keys { |path| names.fetch(path) }
      end
    end

    def for?(cpu)
      architectures.empty? || architectures.include?(cpu)
    end

    private_class_method def self.archive # :nodoc:
      new(format: :archive, needed: [], rpaths: [], assemblies: [], macos_minimum: nil, macos_sdk: nil, glibc_minimum: nil, subsystem: nil,
        soname: nil, architectures: [])
    end

    private_class_method def self.with_machine(path, binary) # :nodoc:
      return binary unless binary.format == :elf

      header = File.binread(path, 20).to_s
      return binary if header.bytesize < 20

      machine = header.byteslice(18, 2).to_s.unpack1((header.getbyte(5) == 2) ? "n" : "v")
      binary.with(architectures: [ELF_MACHINES.fetch(machine) { "e_machine #{machine}" }])
    end

    private_class_method def self.with_assemblies(path, binary) # :nodoc:
      return binary unless binary.format == :pe

      binary.with(assemblies: File.binread(path).scan(ASSEMBLY).flatten.map(&:to_s).uniq)
    end
  end
end

require_relative "binary/objdump"
require_relative "binary/readobj"
require_relative "binary/readers"
