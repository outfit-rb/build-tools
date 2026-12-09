# frozen_string_literal: true

module Fledge
  class Binary
    # What <tt>objdump -p</tt> prints, GNU's and LLVM's alike, which
    # print ELF's dynamic section and version references in one form (LLVM
    # matches GNU's): a header line per file, "FILE: file format
    # elf64-x86-64", then for ELF a <tt>NEEDED</tt> line per library, a
    # <tt>SONAME</tt> line for a library that names itself, a
    # <tt>RUNPATH</tt> or <tt>RPATH</tt> line for a file that lists where
    # to look for the libraries it needs, and, under
    # "Version References:", a line per symbol version, and for
    # Mach-O the header, with its processor, and each load command, as
    # <tt>otool -h -l</tt> prints them (LLVM's objdump is otool's own
    # code, llvm-otool), once for each slice of a universal file.
    module Objdump # :nodoc:
      # What to run the tool with before the files.
      ARGUMENTS = ["-p"].freeze

      # A file's header line, "FILE: file format FORMAT", and a universal
      # Mach-O file's, which Xcode's objdump prints with no format, as
      # otool does: "FILE:" alone when the file has a slice for this
      # computer's processor, the one slice it then prints, and otherwise
      # "FILE (architecture ARCH):" before each slice.
      HEADER = /\A(.+?)(?: \(architecture [^)]+\))?:(?:\s+file format .+?)?\s*\z/

      # The load commands that name a dylib the loader must find
      # (Apple's mach-o/loader.h).
      DYLIB_COMMANDS = %w[LC_LOAD_DYLIB LC_LOAD_WEAK_DYLIB LC_REEXPORT_DYLIB LC_LAZY_LOAD_DYLIB LC_LOAD_UPWARD_DYLIB].freeze

      # By the cputype a Mach-O file's header gives, as otool prints it,
      # the processor's name in Binary#architectures. An arm64e file's is
      # ARM64 too, with a subtype of E.
      MACHO_CPUS = { "X86_64" => "x86_64", "ARM64" => "aarch64", "I386" => "i386", "ARM" => "arm" }.freeze

      # The options Fledge::Binary::Readers runs the tool with.
      def self.arguments
        ARGUMENTS
      end

      # What the tool printed for each of +paths+ it read, by path.
      def self.sections(output, paths)
        known = paths.to_h { |path| [path, true] }
        sections = {} # : Hash[String, String]
        current = nil # : String?
        output.each_line do |line|
          found = HEADER.match(line.chomp)
          current = found[1].to_s if found && known.key?(found[1].to_s)
          sections[current] = "#{sections[current]}#{line}" if current
        end
        sections
      end

      # Whether +error+, what the tool wrote to its standard error, says
      # it did not recognize the file at +path+: LLVM's "error: 'PATH':",
      # or GNU's "PATH: file format not recognized".
      def self.rejected?(error, path)
        error.include?("'#{path}'") || error.include?("#{path}: ")
      end

      # The Binary +section+ describes: for a universal Mach-O file, the
      # union of the slices the tool printed, each slice's load commands in
      # turn. An ELF
      # file's processor is not in what the tool prints (Binary.read).
      def self.binary(section)
        if section.match?(/^Mach header\s*$/)
          commands = section.split(/^Load command \d+\s*$/)
          Binary.new(format: :macho, needed: dylibs(commands), rpaths: rpaths(commands), assemblies: [], macos_minimum: macos(commands),
            macos_sdk: macos_sdk(commands), glibc_minimum: nil, subsystem: nil, soname: install_name(commands), architectures: cpus(section))
        else
          Binary.new(format: :elf, needed: section.scan(/^\s+NEEDED\s+(\S+)\s*$/).flatten.map(&:to_s).uniq, rpaths: run_paths(section), assemblies: [],
            macos_minimum: nil, macos_sdk: nil, glibc_minimum: glibc(section), subsystem: nil, soname: section[/^\s+SONAME\s+(\S+)\s*$/, 1], architectures: [])
        end
      end

      # The folders an ELF file's RUNPATH, or else its older RPATH, lists,
      # in order, which the dynamic loader searches for a library the file
      # needs.
      def self.run_paths(section)
        listed = section[/^\s+RUNPATH\s+(.+?)\s*$/, 1] || section[/^\s+RPATH\s+(.+?)\s*$/, 1]
        listed.to_s.split(":")
      end

      # The processors the Mach-O headers in +section+ name, one for each
      # slice: "MH_MAGIC_64 ARM64 ALL ...".
      def self.cpus(section)
        section.scan(/^\s*MH_MAGIC(?:_64)?\s+(\S+)/).flatten.map { |cpu| MACHO_CPUS.fetch(cpu.to_s) { cpu.to_s.downcase } }.uniq
      end

      # The run paths the LC_RPATH load +commands+ name, in order.
      def self.rpaths(commands)
        commands.filter_map { |command| command[/^\s*path (.+?) \(offset \d+\)\s*$/, 1] if command[/^\s*cmd (\S+)\s*$/, 1] == "LC_RPATH" }
      end

      # The install name a dylib's LC_ID_DYLIB load command among
      # +commands+ gives it, or +nil+ for a file that has none, such as a
      # bundle.
      def self.install_name(commands)
        commands.each do |command|
          return command[/^\s*name (.+?) \(offset \d+\)\s*$/, 1] if command[/^\s*cmd (\S+)\s*$/, 1] == "LC_ID_DYLIB"
        end
        nil
      end

      # The dylibs the load +commands+ name, once each.
      def self.dylibs(commands)
        commands.filter_map do |command|
          command[/^\s*name (.+?) \(offset \d+\)\s*$/, 1] if DYLIB_COMMANDS.include?(command[/^\s*cmd (\S+)\s*$/, 1])
        end.uniq
      end

      # The newest macOS the load +commands+ say the file runs on: an
      # LC_BUILD_VERSION's minos for platform macos, or an older
      # LC_VERSION_MIN_MACOSX's version.
      def self.macos(commands)
        versions = macos_commands(commands).filter_map { |command| command[/^\s*(?:minos|version) (\S+)\s*$/, 1] }
        newest(versions.map { |version| major_minor(version) })
      end

      # The newest SDK the macOS load +commands+ (#macos_commands) record
      # the file was built against.
      def self.macos_sdk(commands)
        newest(macos_commands(commands).filter_map { |command| command[/^\s*sdk (\d\S*)\s*$/, 1] })
      end

      # The load +commands+ that say what macOS a file is for: an
      # LC_BUILD_VERSION for platform macos, or an older
      # LC_VERSION_MIN_MACOSX.
      def self.macos_commands(commands)
        commands.select do |command|
          case command[/^\s*cmd (\S+)\s*$/, 1]
          when "LC_BUILD_VERSION" then command[/^\s*platform (\S+)\s*$/, 1] == "macos"
          when "LC_VERSION_MIN_MACOSX" then true
          end
        end
      end

      # The greatest of +versions+, or +nil+ when there are none.
      def self.newest(versions)
        versions.max_by { |version| Gem::Version.new(version) }
      end

      # The newest <tt>GLIBC_X.Y</tt> among the file's version
      # references, as X.Y.
      def self.glibc(section)
        references = section[/^Version References:\s*\n(.*?)(?:\n\s*\n|\z)/m, 1].to_s
        references.scan(/\sGLIBC_(\d+(?:\.\d+)+)\s*$/).flatten.map(&:to_s).max_by { |version| Gem::Version.new(version) }
      end

      # +version+ as MAJOR.MINOR.
      def self.major_minor(version)
        major, minor = version.split(".")
        "#{major}.#{minor || 0}"
      end
    end
  end
end
