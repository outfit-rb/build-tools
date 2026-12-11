# frozen_string_literal: true

require "open3"

module Outfit
  class Binary
    class Readers < Data.define(:commands, :install)
      DIALECTS = { elf: Objdump, macho: Objdump, pe: Readobj }.freeze

      BATCH = 64

      def self.local(os, readobj: nil)
        case os
        when "darwin"
          new(commands: { elf: "objdump", macho: "objdump" },
            install: "Install Xcode's command line tools (xcode-select --install), whose objdump reads compiled files.")
        when "linux", "linux-musl"
          new(commands: { elf: "objdump" },
            install: "Install binutils, whose objdump reads compiled files (sudo apt install binutils, sudo dnf install binutils).")
        else
          new(commands: readobj ? { pe: readobj } : {}, install: "Install llvm-mingw, whose llvm-readobj reads compiled files (inputs/sources.yml pins it).")
        end
      end

      def self.llvm(bin)
        objdump = File.join(bin, "llvm-objdump")
        new(commands: { elf: objdump, macho: objdump, pe: File.join(bin, "llvm-readobj") },
          install: "#{bin} needs LLVM's llvm-objdump and llvm-readobj, as the llvm-mingw inputs/sources.yml pins has them.")
      end

      def reads?(format)
        commands.key?(format)
      end

      def merge(other)
        with(commands: other.commands.merge(commands))
      end

      def read(format, paths)
        command = commands.fetch(format) { raise Error, "no tool on this computer reads #{format} files, such as #{paths.first}. #{install}" }
        dialect = DIALECTS.fetch(format)
        found = {} # : Hash[String, Binary?]
        pending = paths
        until pending.empty?
          batch = pending.first(BATCH)
          output, error = capture(command, *dialect.arguments, *batch)
          sections = dialect.sections(output, batch)
          refused = batch.reject { |path| sections.key?(path) }.select { |path| dialect.rejected?(error, path) }
          raise Error, "#{File.basename(command)} could not read #{batch.first}. #{install}\n#{error.strip}" if sections.empty? && refused.empty?

          sections.each { |path, section| found[path] = dialect.binary(section) }
          refused.each { |path| found[path] = nil }
          pending = pending.reject { |path| found.key?(path) }
        end
        found.compact
      end

      private def capture(*command)
        output, error, = Open3.capture3(*command, binmode: true)
        [output.force_encoding(Encoding::UTF_8).scrub, error.force_encoding(Encoding::UTF_8).scrub]
      rescue SystemCallError => e
        raise Error, "reading compiled files needs #{File.basename(command.first.to_s)}, which could not run (#{e.message}). #{install}"
      end
    end
  end
end
