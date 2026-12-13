# frozen_string_literal: true

require "fileutils"
require "yaml"
require_relative "download_cache"
require_relative "../lib/outfit/error"
require_relative "../lib/outfit/platform"

# LLVM's llvm-objdump and llvm-readobj, which read ELF, Mach-O, and PE
# files on every computer (Outfit::Binary::Readers.llvm), from the
# llvm-mingw that inputs/sources.yml pins for this computer, so the
# tests read compiled files with the LLVM the license audit reads them
# with. tasks/setup.rb unpacks them, and the tests find them where it
# did, with no network.
#
# Only the two programs and the libraries they load are unpacked, into
# a folder of the computer's cache named for the archive's SHA-256: the
# rest of llvm-mingw is its compilers and sysroots, gigabytes no test
# reads. Every checkout on the computer shares the folder, and a pin
# that moves unpacks into a new one.
class LlvmTools
  # The archive's members that the readers need: the programs, and
  # libLLVM with what it loads on Windows (libc++ and libunwind), each
  # under the release's one top folder. On Linux and macOS libLLVM is in
  # lib/, which the programs' RUNPATH names; on Windows it is beside them.
  MEMBERS = %r{\A[^/]+/(?:bin/llvm-(?:objdump|readobj)(?:\.exe)?|lib/libLLVM[^/]*|bin/(?:libLLVM[^/]*|libc\+\+|libunwind)\.dll)\z}

  # The programs that must be among the members.
  PROGRAMS = %w[llvm-objdump llvm-readobj].freeze

  # The tools for this computer: the pin inputs/sources.yml under +root+
  # gives the platform of +gem_platform+, unpacked in the cache that
  # +env+ names (DownloadCache.folder's parent).
  def self.for_this_computer(root: File.expand_path("..", __dir__), env: ENV, gem_platform: Gem::Platform.local)
    host = Outfit::Platform.local(gem_platform).name
    hosts = YAML.safe_load_file(File.join(root, "inputs", "sources.yml")).fetch("llvm-mingw").fetch("hosts")
    pin = hosts.fetch(host) { raise Outfit::Error, "inputs/sources.yml pins no llvm-mingw for #{host}, whose tools read compiled files" }
    new(pin:, cache: File.dirname(DownloadCache.folder(env)))
  end

  # The tools from +pin+ (url, sha256, and mirrors, as inputs/sources.yml
  # gives a host's llvm-mingw), unpacked under the folder +cache+.
  def initialize(pin:, cache:)
    @pin = pin
    @cache = cache
  end

  # The folder the tools are unpacked into, named for the archive's
  # SHA-256.
  def folder
    File.join(@cache, "llvm-tools", @pin.fetch("sha256").downcase)
  end

  # The folder that holds llvm-objdump and llvm-readobj.
  def bin
    File.join(folder, "bin")
  end

  # Whether the tools are unpacked. The folder appears whole, by a
  # rename, only once every member is in it.
  def installed?
    Dir.exist?(folder)
  end

  # Unpacks the tools unless they are there, from the archive +downloads+
  # (a DownloadCache) fetches and checks against the pin's SHA-256, and
  # says whether it succeeded. +run+ starts each command, an array of
  # words, handing the block each line it writes, and answers whether it
  # succeeded, as Setup's steps do. Raises Outfit::Error when the archive
  # cannot be downloaded or holds no readers.
  def install(run, downloads: DownloadCache.new)
    return true if installed?

    archive = downloads.fetch(@pin.fetch("url"), @pin.fetch("sha256"), mirrors: @pin.fetch("mirrors", []))
    names = []
    run.call(list(archive)) { |line| names << line.chomp.delete_prefix("Path = ") } or return false
    unpack(archive, members(names, archive), run)
  end

  # The names among +names+ that the readers need, or Outfit::Error,
  # naming +archive+, when the programs are not among them.
  def members(names, archive)
    wanted = names.select { |name| name.tr("\\", "/").match?(MEMBERS) }
    missing = PROGRAMS.reject { |program| wanted.any? { |name| File.basename(name.tr("\\", "/"), ".exe") == program } }
    raise Outfit::Error, "#{archive} holds no #{missing.join(' or ')}" unless missing.empty?

    wanted
  end

  # The command that lists +archive+'s members: tar for a tarball, and
  # for a zip file the 7-Zip mise.toml pins on Windows, whose -slt lists
  # each as "Path = NAME".
  def list(archive)
    zip?(archive) ? ["mise", "x", "--", "7za", "l", "-ba", "-slt", archive] : ["tar", "-tJf", archive]
  end

  # The command that unpacks +members+ of +archive+ into +into+.
  def extract(archive, into, members)
    zip?(archive) ? ["mise", "x", "--", "7za", "x", "-y", "-bd", "-o#{into}", archive, *members] : ["tar", "-xJf", archive, "-C", into, *members]
  end

  private def zip?(archive) = archive.end_with?(".zip")

  # Unpacks +members+ beside the folder, then renames the release's top
  # folder into place, so a setup cut short leaves no folder that looks
  # whole.
  private def unpack(archive, members, run)
    part = "#{folder}.part"
    FileUtils.rm_rf(part)
    FileUtils.mkdir_p(part)
    begin
      return false unless run.call(extract(archive, part, members)) { nil }

      top = Dir.children(part)
      raise Outfit::Error, "#{archive} does not hold one folder: #{top}" unless top.size == 1

      File.rename(File.join(part, top.first.to_s), folder)
      true
    ensure
      FileUtils.rm_rf(part)
    end
  end
end
