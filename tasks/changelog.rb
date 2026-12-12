# frozen_string_literal: true

# A changelog in Keep a Changelog's form, as the pin watch records a
# move of a pin in it: one line under the unreleased changes for each
# input, which names the version the pin moved to and the one the next
# release's readers last had.
#
#   Changelog.new("CHANGELOG.md").moved(text, "OpenSSL", "3.5.4", "3.5.5")
#   # => text with "- OpenSSL 3.5.5, from 3.5.4." under ### Changed
class Changelog
  # A changelog with nowhere to record a move.
  class Error < StandardError; end

  # The changelog at +path+, which names it in errors.
  def initialize(path)
    @path = path
  end

  # +text+, the changelog, with the move of +title+ from +from+ to +to+
  # under the unreleased changes: a line already there for +title+ keeps
  # the version it moved from, since the next release's readers never had
  # the one between.
  def moved(text, title, from, to)
    head = text.index("## [Unreleased]\n") or raise Error, "#{@path} has no [Unreleased] section"
    stop = text.index(/^## \[/, head + 1) || text.size
    section = text[head...stop]
    line = /^- #{Regexp.escape(title)} \S+, from (\S+)\.\n/
    section = if (earlier = section[line, 1]) then section.sub(line, entry(title, earlier, to))
    elsif section.include?("### Changed\n\n") then section.sub(/^### Changed\n\n(?:- .*\n)*/) { |list| list + entry(title, from, to) }
    else
      at = section.index(/^### (?:Deprecated|Removed|Fixed|Security)\n/) || section.size
      blank = section[0...at].end_with?("\n\n") ? "" : "\n"
      section.dup.insert(at, "#{blank}### Changed\n\n#{entry(title, from, to)}\n")
    end
    (text[0...head] + section + text[stop..].to_s).sub(/\n+\z/, "\n")
  end

  private def entry(title, from, to)
    "- #{title} #{to}, from #{from}.\n"
  end
end
