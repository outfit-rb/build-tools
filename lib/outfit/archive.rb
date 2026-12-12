# frozen_string_literal: true

require "fileutils"
require_relative "command"

module Outfit
  module Archive
    TAR_GZ = ".tar.gz"

    INSTALL = "Every macOS, Linux, and Windows 11 or newer has one; install tar."

    def self.pack(folder, to:)
      FileUtils.rm_f(to)
      parent = File.dirname(folder)
      file = (File.dirname(to) == parent) ? File.basename(to) : File.expand_path(to)
      Command.run(tar, "-cz", *neutral_owner, "-f", file, File.basename(folder), env: { "COPYFILE_DISABLE" => "1" }, chdir: parent, install: INSTALL)
      to
    end

    private_class_method def self.neutral_owner
      version = Command.read(tar, "--version", install: INSTALL)
      return ["--owner=0", "--group=0", "--numeric-owner"] if version.include?("GNU tar")

      ["--uid", "0", "--gid", "0", "--numeric-owner"]
    end

    def self.unpack(archive, into:, only: [])
      FileUtils.mkdir_p(into)
      if Gem.win_platform?
        Command.run(tar, "-xf", "-", *only, chdir: into, input: archive, install: INSTALL)
      else
        Command.run(tar, "-xf", archive, "-C", into, *only, install: INSTALL)
      end
      into
    end

    def self.names(archive)
      listing = Gem.win_platform? ? Command.read(tar, "-tf", "-", input: archive, install: INSTALL) : Command.read(tar, "-tf", archive, install: INSTALL)
      listing.force_encoding(Encoding::UTF_8).lines(chomp: true)
    end

    def self.read(archive, name)
      return Command.read(tar, "-xOf", "-", name, input: archive, install: INSTALL) if Gem.win_platform?

      Command.read(tar, "-xOf", archive, name, install: INSTALL)
    end

    def self.tar
      return "tar" unless Gem.win_platform?

      File.join(ENV.fetch("SystemRoot", "C:\\Windows"), "System32", "tar.exe")
    end
  end
end
