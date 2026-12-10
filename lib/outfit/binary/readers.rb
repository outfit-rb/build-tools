# frozen_string_literal: true

require "open3"

module Outfit
  class Binary
    # Which tool reads which format of compiled file on this computer,
    # and how to get them.
    #
    # Each platform's ruby is built on that platform, so a build reads
    # its own platform's format with that
    # platform's tool: on a Mac, Xcode's command line tools' objdump
    # (LLVM's), which compiling a gem needs anyway; on Linux, binutils'
    # objdump; on Windows, the llvm-readobj the Windows ruby carries in
    # its <tt>tools</tt> folder, since Windows has no such tool. The
    # license audit, which reads every format of every platform's ruby
    # on one Linux computer in CI, uses LLVM's own llvm-objdump and
    # llvm-readobj, from the llvm-mingw or Android NDK that
    # <tt>inputs/sources.yml</tt> pins (#llvm).
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Outfit::Binary::Readers.local("linux").reads?(:elf)                 # => true
    #   Outfit::Binary::Readers.llvm("tmp/llvm-mingw/bin").reads?(:macho)  # => true
    #--
    # SPDX-SnippetEnd
    #++
    class Readers < Data.define(:commands, :install)
      ##
      # :attr_reader: commands
      # The tool that reads each format, by format.

      ##
      # :attr_reader: install
      # What to install when a tool is missing.

      # How each format's tool prints what a build reads.
      DIALECTS = { elf: Objdump, macho: Objdump, pe: Readobj }.freeze

      # How many files to hand a tool at once, well inside Windows' limit
      # on the length of a command line.
      BATCH = 64

      # The readers a build uses on a computer whose
      # operating system is +os+ (Outfit::Platform#os): on Windows,
      # +readobj+, the ruby's llvm-readobj.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Outfit::Binary::Readers.local("windows", readobj: "tools/llvm-readobj.exe").reads?(:pe) # => true
      #--
      # SPDX-SnippetEnd
      #++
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

      # LLVM's readers in the folder +bin+, which read every format.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Outfit::Binary::Readers.llvm("/opt/llvm-mingw/bin").commands[:pe] # => "/opt/llvm-mingw/bin/llvm-readobj"
      #--
      # SPDX-SnippetEnd
      #++
      def self.llvm(bin)
        objdump = File.join(bin, "llvm-objdump")
        new(commands: { elf: objdump, macho: objdump, pe: File.join(bin, "llvm-readobj") },
          install: "#{bin} needs LLVM's llvm-objdump and llvm-readobj, as the llvm-mingw inputs/sources.yml pins has them.")
      end

      # Whether a tool here reads +format+.
      def reads?(format)
        commands.key?(format)
      end

      # These readers, with +other+'s for the formats these do not read.
      def merge(other)
        with(commands: other.commands.merge(commands))
      end

      # What the tool for +format+ says of each of +paths+, files of that
      # format, by path, as a Binary without assemblies: each it does not
      # recognize is left out. Raises Outfit::Error when no tool here
      # reads +format+, or the tool fails.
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

      # The tool's standard output and error. A tool that stops at the
      # first file it does not recognize, as LLVM's do, fails with the
      # files before it read, which #read keeps, reading the rest again.
      private def capture(*command)
        output, error, = Open3.capture3(*command, binmode: true)
        [output.force_encoding(Encoding::UTF_8).scrub, error.force_encoding(Encoding::UTF_8).scrub]
      rescue SystemCallError => e
        raise Error, "reading compiled files needs #{File.basename(command.first.to_s)}, which could not run (#{e.message}). #{install}"
      end
    end
  end
end
