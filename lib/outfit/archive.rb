# frozen_string_literal: true

require "fileutils"
require_relative "command"

module Outfit
  module Archive
    TAR_GZ = ".tar.gz"

    INSTALL = "Every macOS, Linux, and Windows 11 or newer has one; install tar."

    class Tar < Data.define(:command, :stdin)
      def self.local(windows: Gem.win_platform?, env: ENV)
        return new(command: "tar", stdin: false) unless windows

        new(command: File.join(env["SystemRoot"] || "C:\\Windows", "System32", "tar.exe"), stdin: true)
      end
    end

    def self.pack(folder, to:, tar: Tar.local)
      FileUtils.rm_f(to)
      parent = File.dirname(folder)
      file = (File.dirname(to) == parent) ? File.basename(to) : File.expand_path(to)
      owner = neutral_owner(Command.read(tar.command, "--version", install: INSTALL))
      Command.run(tar.command, "-cz", *owner, "-f", file, File.basename(folder), env: { "COPYFILE_DISABLE" => "1" }, chdir: parent, install: INSTALL)
      to
    end

    def self.neutral_owner(version)
      return ["--owner=0", "--group=0", "--numeric-owner"] if version.include?("GNU tar")

      ["--uid", "0", "--gid", "0", "--numeric-owner"]
    end

    def self.unpack(archive, into:, only: [], tar: Tar.local)
      FileUtils.mkdir_p(into)
      if tar.stdin
        Command.run(tar.command, "-xf", "-", *only, chdir: into, input: archive, install: INSTALL)
      else
        Command.run(tar.command, "-xf", archive, "-C", into, *only, install: INSTALL)
      end
      into
    end

    def self.names(archive, tar: Tar.local)
      listing = tar.stdin ? Command.read(tar.command, "-tf", "-", input: archive, install: INSTALL) : Command.read(tar.command, "-tf", archive, install: INSTALL)
      listing.force_encoding(Encoding::UTF_8).lines(chomp: true)
    end

    def self.read(archive, name, tar: Tar.local)
      return Command.read(tar.command, "-xOf", "-", name, input: archive, install: INSTALL) if tar.stdin

      Command.read(tar.command, "-xOf", archive, name, install: INSTALL)
    end
  end
end
