# frozen_string_literal: true

require "fileutils"
require_relative "../../tasks/ruby_builder"

# Source files that Outfit's patches apply to, made from the patches
# themselves, so that a test needs no download of Ruby's or OpenSSL's
# source: each file a series changes holds the lines its hunks match.
module PatchedSource
  # Writes into +folder+ each file +platform+'s series in the line folder
  # +line+ changes, holding the lines its hunks match, in order.
  def self.write(folder, line, platform)
    files = Hash.new { |hash, file| hash[file] = +"" }
    Series.load(line, platform).patches.each do |patch|
      file = nil
      File.foreach(patch) do |text|
        next file = text.delete_prefix("--- a/").chomp if text.start_with?("--- a/")
        next file = nil if text.start_with?("--- ")

        files[file] << text[1..] if file && text.match?(/\A[ -]/)
      end
    end
    files.each do |file, text|
      FileUtils.mkdir_p(File.dirname(File.join(folder, file)))
      File.write(File.join(folder, file), text)
    end
  end
end
