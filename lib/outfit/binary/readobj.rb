# frozen_string_literal: true

module Outfit
  class Binary
    module Readobj # :nodoc:
      ARGUMENTS = ["--file-headers", "--coff-imports"].freeze

      def self.arguments
        ARGUMENTS
      end

      def self.sections(output, paths)
        known = paths.to_h { |path| [path, true] }
        sections = {} # : Hash[String, String]
        current = nil # : String?
        output.each_line do |line|
          name = line[/\AFile: (.+?)\s*\z/, 1]
          current = name.to_s if name && known.key?(name.to_s)
          sections[current] = "#{sections[current]}#{line}" if current
        end
        sections
      end

      def self.rejected?(error, path)
        error.include?("'#{path}'")
      end

      def self.binary(section)
        subsystem = section[/^\s*Subsystem: \S+ \(0x(\h+)\)\s*$/, 1]
        Binary.new(format: :pe, needed: section.scan(/^(?:Import|DelayImport) \{\s*\n\s*Name: (.+?)\s*$/).flatten.map(&:to_s).uniq,
          rpaths: [], assemblies: [], macos_minimum: nil, macos_sdk: nil, glibc_minimum: nil, subsystem: subsystem&.to_i(16), soname: nil,
          architectures: [section[/^Arch: (\S+)\s*$/, 1]].compact)
      end
    end
  end
end
