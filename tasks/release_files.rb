# frozen_string_literal: true

require_relative "ruby_builder"

# Checks the folder into which CI gathers every platform's files before
# Cutter publishes them: it must hold exactly the files a release
# publishes (RubyBuilder.platform_assets), so that a release holds every
# platform's ruby or none, and nothing a build left beside them.
#
#   ruby tasks/release_files.rb FOLDER
module ReleaseFiles
  # The names of the files a release publishes, but SHA256SUMS, which
  # Cutter writes, by the platform whose job builds them.
  def self.expected = RubyBuilder.platform_assets

  # What keeps +folder+ from being a release's files, one line each,
  # sorted: each file of +expected+ it lacks, and each entry it holds
  # that +expected+ doesn't name. Empty when it holds exactly those
  # files.
  def self.problems(folder, expected = self.expected)
    names = expected.values.flatten
    present = Dir.children(folder)
    files = present.select { |name| File.file?(File.join(folder, name)) }
    missing = (names - files).map { |name| "missing: #{name}" }
    extra = (present - names).map { |name| "not a release file: #{name}" }
    (missing + extra).sort
  end

  # Checks the folder +argv+ names, says on +out+ or +err+ what it
  # found, and returns the exit status: 0 when it holds the release's
  # files, 1 when it doesn't, and 2 for a wrong command line.
  def self.main(argv, expected: self.expected, out: $stdout, err: $stderr)
    unless argv.size == 1
      err.puts "usage: ruby tasks/release_files.rb FOLDER"
      return 2
    end

    folder = argv.first
    found = problems(folder, expected)
    if found.empty?
      out.puts "#{folder} holds the #{expected.values.sum(&:size)} files a release publishes"
      return 0
    end

    err.puts "#{folder} doesn't hold the files a release publishes:", *found.map { |problem| "  #{problem}" }
    1
  end
end

exit ReleaseFiles.main(ARGV) if $PROGRAM_NAME == __FILE__
