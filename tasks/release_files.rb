# frozen_string_literal: true

require_relative "ruby_builder"

# Checks the folder into which CI gathers every platform's files before
# Cutter publishes them: it must hold exactly the files a release
# publishes (RubyBuilder.platform_assets), so that a release holds every
# platform's ruby or none, and nothing a build left beside them. With
# --each, it must hold all of each platform's files or none of them, and
# some platform's, for a caller whose release holds each ruby that built
# and passed its checks (rubies.yml's report-failures).
#
#   ruby tasks/release_files.rb [--each] FOLDER
module ReleaseFiles
  # The names of the files a release publishes, but SHA256SUMS, which
  # Cutter writes, by the platform whose job builds them.
  def self.expected = RubyBuilder.platform_assets

  # What keeps +folder+ from being a release's files, one line each,
  # sorted: each file of +expected+ it lacks, and each entry it holds
  # that +expected+ doesn't name. With +each+, it lacks no file of a
  # platform it holds none of, but holds some platform's. Empty when it
  # holds the files a release publishes.
  def self.problems(folder, expected = self.expected, each: false)
    present = Dir.children(folder)
    files = present.select { |name| File.file?(File.join(folder, name)) }
    wanted = each ? expected.values.reject { |names| (names & files).empty? } : expected.values
    return ["no platform's files"] if wanted.empty?

    missing = (wanted.flatten - files).map { |name| "missing: #{name}" }
    extra = (present - expected.values.flatten).map { |name| "not a release file: #{name}" }
    (missing + extra).sort
  end

  # The platforms of +expected+ whose every file +folder+ holds, in the
  # order of +expected+.
  def self.held(folder, expected = self.expected)
    files = Dir.children(folder)
    expected.select { |_platform, names| (names - files).empty? }.keys
  end

  # Checks the folder +argv+ names, with --each if +argv+ starts with
  # it, says on +out+ or +err+ what it found, and returns the exit
  # status: 0 when it holds the release's files, 1 when it doesn't, and
  # 2 for a wrong command line.
  def self.main(argv, expected: self.expected, out: $stdout, err: $stderr)
    each = argv.first == "--each"
    folder, *rest = each ? argv.drop(1) : argv
    unless folder && rest.empty?
      err.puts "usage: ruby tasks/release_files.rb [--each] FOLDER"
      return 2
    end

    found = problems(folder, expected, each:)
    unless found.empty?
      err.puts "#{folder} doesn't hold the files a release publishes:", *found.map { |problem| "  #{problem}" }
      return 1
    end

    out.puts each ? held_message(folder, expected) : "#{folder} holds the #{expected.values.sum(&:size)} files a release publishes"
    0
  end

  private_class_method def self.held_message(folder, expected)
    held = held(folder, expected)
    left = expected.keys - held
    "#{folder} holds the files a release publishes for #{held.join(', ')}#{", and none for #{left.join(', ')}" unless left.empty?}"
  end
end

exit ReleaseFiles.main(ARGV) if $PROGRAM_NAME == __FILE__
