# frozen_string_literal: true

require "fileutils"
require_relative "../../lib/outfit/archive"

class RubyBuilder
  # How an opt-in ruby that holds no more than its platform's default
  # ruby is built: as the default ruby's files, from the default ruby's
  # archive, which +default+ (a RubyBuilder) builds or reuses. Ruby is
  # then compiled once for the two rubies, as CI's time allows on every
  # platform, Windows' builds among them, and the opt-in ruby is still a
  # whole folder, which RubyBuilder#call audits file by file under the
  # opt-in ruby's rules. Its notices are left out, for that audit to
  # write afresh.
  #
  # Everything else a recipe answers, such as the computers that build
  # the ruby and the tools that read its files, is +recipe+'s, the
  # platform's own recipe.
  class DefaultCopy
    attr_reader :default

    def initialize(recipe:, default:)
      @recipe = recipe
      @default = default
    end

    def hosts = @recipe.hosts
    def readers = @recipe.readers
    def verify_hardening(stage) = @recipe.verify_hardening(stage)

    # The default ruby, whose files these are, holds no LGPL code linked
    # into a program (Recipe#relink).
    def relink(_stage) = {}

    # Fills the folder +stage+ with the default ruby's files but its
    # notices, and with the files the default ruby left out
    # (LicenseAudit::LEFT_OUT), which only an opt-in ruby holds.
    def build(stage)
      archive = @default.call
      unpacked = File.join(File.dirname(stage), "default")
      FileUtils.rm_rf(unpacked)
      Outfit::Archive.unpack(archive, into: unpacked)
      FileUtils.rm_rf(stage)
      File.rename(File.join(unpacked, @default.top), stage)
      left_out = File.join(stage, LicenseAudit::LEFT_OUT)
      put_back(stage, File.read(left_out)) if File.file?(left_out)
      FileUtils.rm_rf([File.join(stage, "notices"), unpacked])
    end

    # Writes into +stage+ each file +record+ lists, a copy of a file of
    # Ruby's source, from the tarball the default ruby is built from, with
    # the mode Ruby's tool/rbinstall.rb gives the files it copies
    # ($data_mode, 0644), since only a copy is ever left out.
    private def put_back(stage, record)
      files = LicenseAudit.left_out(record)
      RubySource.read(@default.fetch_pin(@default.sources.fetch("ruby")), files.keys).each do |name, bytes|
        path = File.join(stage, files.fetch(name))
        FileUtils.mkdir_p(File.dirname(path))
        File.binwrite(path, bytes)
        File.chmod(0o644, path)
      end
    end
  end
end
