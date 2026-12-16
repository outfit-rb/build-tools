# frozen_string_literal: true

lib = File.expand_path("../lib", __dir__)
$LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)

require "minitest/autorun"
require "digest"
require "fileutils"
require "tmpdir"
require_relative "../lib/outfit/binary"
require_relative "../tasks/llvm_tools"

# Every git a test starts, and every process those start, leaves a test
# repository alone once it returns. A commit otherwise starts
# `git maintenance run --auto --detach`, which keeps writing to
# .git/objects (its maintenance.lock) while a test copies the repository,
# and the copy fails when that file goes.
ENV.update("GIT_CONFIG_COUNT" => "2", "GIT_CONFIG_KEY_0" => "maintenance.auto", "GIT_CONFIG_VALUE_0" => "false",
  "GIT_CONFIG_KEY_1" => "gc.auto", "GIT_CONFIG_VALUE_1" => "0")

# The tools the tests read compiled files with (Outfit::Binary::Readers):
# this computer's own, and for the formats they do not read, the LLVM
# tools bin/setup unpacks from the llvm-mingw inputs/sources.yml pins
# (LlvmTools), so every test of a compiled file runs on every system.
module TestReaders
  # This computer's operating system, as Outfit::Platform#os names it.
  def self.os
    return "windows" if Gem.win_platform?

    RUBY_PLATFORM.include?("darwin") ? "darwin" : "linux"
  end

  # The readers, all of them. Raises when bin/setup has not unpacked the
  # LLVM tools, since a test without them would prove nothing.
  def self.all
    @all ||= begin
      llvm = LlvmTools.for_this_computer
      raise "#{llvm.bin} holds no LLVM tools to read compiled files with; run bin/setup, which unpacks them there" unless llvm.installed?

      Outfit::Binary::Readers.local(os).merge(Outfit::Binary::Readers.llvm(llvm.bin))
    end
  end
end
