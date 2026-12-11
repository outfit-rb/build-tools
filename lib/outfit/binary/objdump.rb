# frozen_string_literal: true

module Outfit
  class Binary
    module Objdump # :nodoc:
      ARGUMENTS = ["-p"].freeze

      HEADER = /\A(.+?)(?: \(architecture [^)]+\))?:(?:\s+file format .+?)?\s*\z/

      DYLIB_COMMANDS = %w[LC_LOAD_DYLIB LC_LOAD_WEAK_DYLIB LC_REEXPORT_DYLIB LC_LAZY_LOAD_DYLIB LC_LOAD_UPWARD_DYLIB].freeze

      MACHO_CPUS = { "X86_64" => "x86_64", "ARM64" => "aarch64", "I386" => "i386", "ARM" => "arm" }.freeze

      def self.arguments
        ARGUMENTS
      end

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

      def self.rejected?(error, path)
        error.include?("'#{path}'") || error.include?("#{path}: ")
      end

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

      def self.run_paths(section)
        listed = section[/^\s+RUNPATH\s+(.+?)\s*$/, 1] || section[/^\s+RPATH\s+(.+?)\s*$/, 1]
        listed.to_s.split(":")
      end

      def self.cpus(section)
        section.scan(/^\s*MH_MAGIC(?:_64)?\s+(\S+)/).flatten.map { |cpu| MACHO_CPUS.fetch(cpu.to_s) { cpu.to_s.downcase } }.uniq
      end

      def self.rpaths(commands)
        commands.filter_map { |command| command[/^\s*path (.+?) \(offset \d+\)\s*$/, 1] if command[/^\s*cmd (\S+)\s*$/, 1] == "LC_RPATH" }
      end

      def self.install_name(commands)
        commands.each do |command|
          return command[/^\s*name (.+?) \(offset \d+\)\s*$/, 1] if command[/^\s*cmd (\S+)\s*$/, 1] == "LC_ID_DYLIB"
        end
        nil
      end

      def self.dylibs(commands)
        commands.filter_map do |command|
          command[/^\s*name (.+?) \(offset \d+\)\s*$/, 1] if DYLIB_COMMANDS.include?(command[/^\s*cmd (\S+)\s*$/, 1])
        end.uniq
      end

      def self.macos(commands)
        versions = macos_commands(commands).filter_map { |command| command[/^\s*(?:minos|version) (\S+)\s*$/, 1] }
        newest(versions.map { |version| major_minor(version) })
      end

      def self.macos_sdk(commands)
        newest(macos_commands(commands).filter_map { |command| command[/^\s*sdk (\d\S*)\s*$/, 1] })
      end

      def self.macos_commands(commands)
        commands.select do |command|
          case command[/^\s*cmd (\S+)\s*$/, 1]
          when "LC_BUILD_VERSION" then command[/^\s*platform (\S+)\s*$/, 1] == "macos"
          when "LC_VERSION_MIN_MACOSX" then true
          end
        end
      end

      def self.newest(versions)
        versions.max_by { |version| Gem::Version.new(version) }
      end

      def self.glibc(section)
        references = section[/^Version References:\s*\n(.*?)(?:\n\s*\n|\z)/m, 1].to_s
        references.scan(/\sGLIBC_(\d+(?:\.\d+)+)\s*$/).flatten.map(&:to_s).max_by { |version| Gem::Version.new(version) }
      end

      def self.major_minor(version)
        major, minor = version.split(".")
        "#{major}.#{minor || 0}"
      end
    end
  end
end
