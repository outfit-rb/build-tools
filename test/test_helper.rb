# frozen_string_literal: true

lib = File.expand_path("../lib", __dir__)
$LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)

require "minitest/autorun"
require "digest"
require "fileutils"
require "tmpdir"

# The tools the tests read compiled files with (Outfit::Binary::Readers):
# this computer's own, and for the formats they do not read, LLVM's, in
# the folder OUTFIT_LLVM names (CI's gate sets it to the pinned
# llvm-mingw's bin). A test of a format no tool here reads skips, unless
# OUTFIT_REQUIRE_READERS is set, as the gate sets it.
module TestReaders
  # This computer's operating system, as Outfit::Platform#os names it.
  def self.os
    return "windows" if Gem.win_platform?

    RUBY_PLATFORM.include?("darwin") ? "darwin" : "linux"
  end

  # The readers, all of them.
  def self.all
    @all ||= begin
      local = Outfit::Binary::Readers.local(os)
      llvm = ENV.fetch("OUTFIT_LLVM", "")
      llvm.empty? ? local : local.merge(Outfit::Binary::Readers.llvm(llvm))
    end
  end

  # Skips +test+ unless a tool here reads each of +formats+.
  def self.need(test, *formats)
    missing = formats.reject { |format| all.reads?(format) }
    return if missing.empty?

    message = "no tool on this computer reads #{missing.join(' or ')} files; set OUTFIT_LLVM to an LLVM bin folder"
    ENV["OUTFIT_REQUIRE_READERS"] ? test.flunk(message) : test.skip(message)
  end
end
