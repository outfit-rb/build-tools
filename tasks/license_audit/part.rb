# frozen_string_literal: true

class LicenseAudit
  # Code inside a component that comes with terms of its own, such as
  # each piece of code Ruby's LEGAL lists inside Ruby: the paths its
  # component's LEGAL names it by, its license, the files of a ruby that
  # are wholly this code (+files+), and those it is compiled into with
  # other code (+compiled_into+), where "library" stands for the files
  # its component is compiled into. One that no ruby holds says +why+.
  # LEGAL doesn't list the paths of one that is +unlisted+: the files
  # themselves give its terms (LicenseAudit::Code).
  class Part < Data.define(:paths, :license, :files, :compiled_into, :why)
    # The token of +compiled_into+ for the files the part's component is
    # compiled into, such as Ruby's library.
    LIBRARY = "library"

    # Whether the part +entry+ describes +platform+'s ruby, its opt-in
    # ruby with +opt_in+: one with platforms describes only theirs, and
    # one with opt_in only those rubies, as an entry of the map does
    # (LicenseAudit.entries); one with neither, every ruby its component
    # describes.
    def self.describes?(entry, platform, opt_in:)
      entry.fetch("platforms") { [platform] }.include?(platform) && entry.fetch("opt_in", opt_in) == opt_in
    end

    def self.from_map(entry)
      new(paths: entry.fetch("paths"), license: entry.fetch("license", "NONE"), files: Array(entry["files"]),
        compiled_into: Array(entry["compiled_into"]), why: entry["why"])
    end

    # The paths, as its component's LEGAL names them, for a message.
    def name
      paths.join(", ")
    end

    # Whether +path+, a file of its component's source, holds this part's
    # code: a path its component's LEGAL names it by, or a file under one.
    # LEGAL writes an @ as \\@, as RDoc reads it.
    def covers?(path)
      paths.map { |listed| listed.gsub("\\@", "@") }.any? { |listed| path == listed || path.start_with?("#{listed}/") }
    end
  end
end
