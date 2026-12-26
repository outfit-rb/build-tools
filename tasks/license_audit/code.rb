# frozen_string_literal: true

require_relative "archives"
require_relative "credits"
require_relative "terms"

class LicenseAudit
  # The source files that a ruby's components are compiled from, or are
  # copies of, in the archives inputs/sources.yml pins, and what their
  # comments say of copyright and terms (Terms, Credits).
  #
  # An entry of the license map says where its code is: +pin+, the path of a
  # pin in inputs/sources.yml, and +code+, a name in the map's table of code,
  # which says which of the archive's files count (Files). A gem that Ruby
  # bundles is read from the folder of Ruby's source that holds it, by the
  # table's GEMS.
  class Code
    GEMS = "gems"

    # The pin of Ruby's source, and the folder of it that holds the bundled
    # gems, unpacked.
    RUBY = "ruby"
    BUNDLED = ".bundle/gems"

    # The pattern of every file.
    ALL = "**"

    # Which files of an archive count on a platform: those that match
    # +files+, but none that matches +except+; a file that matches +copied+
    # is one a ruby holds as it is, its comments with it. Every file counts
    # that nobody left out, so that one a new release adds does.
    Files = Data.define(:files, :except, :copied) do
      # Those that +entry+ of the map's table gives for +platform+.
      def self.from_map(entry, platform)
        except = entry.fetch("except", []).select { |each| each.fetch("platforms") { [platform] }.include?(platform) }
        new(files: entry.fetch("files", [ALL]), except: except.flat_map { |each| each.fetch("files") }, copied: entry.fetch("copied", []))
      end

      def counts?(path)
        matches?(files, path) && !matches?(except, path)
      end

      def copied?(path)
        matches?(copied, path)
      end

      # The patterns of +files+ that match none of +paths+, but the one for
      # every file, which a default gem's folder has none for: its files are
      # Ruby's.
      def unmatched(paths)
        (files - [ALL]).reject { |pattern| paths.any? { |path| matches?([pattern], path) } }
      end

      private def matches?(patterns, path)
        patterns.any? { |pattern| File.fnmatch(pattern.sub(%r{(\A|/)\*\*\z}, '\1**/*'), path, File::FNM_PATHNAME | File::FNM_EXTGLOB | File::FNM_DOTMATCH) }
      end
    end

    # +map+ is the license map and +sources+ the pins, parsed; +notices+ is
    # the folder of notices, which holds the words of some terms; and
    # +fetch+ gives the path of a pin's archive.
    def initialize(map:, sources:, fetch:, notices: Notices::NOTICES)
      @tables = map.fetch("code", {})
      @terms = Terms.new(map.fetch("terms", []), notices:)
      @archives = Archives.new(sources, fetch)
    end

    # What the files of +component+ say in the ruby of +platform+, or nil
    # when the map doesn't say which its files are. A file of a part that is
    # in +absent+ (LicenseAudit::Part) doesn't count: that code is in no file
    # of this ruby.
    def credits(component, platform:, absent: [])
      table = @tables[component.gem_dir ? GEMS : component.code] or return nil
      files = Files.from_map(table, platform)
      comments = comments(component)
      said = comments.select { |path, _found| files.counts?(path) && absent.none? { |part| part.covers?(path) } }
        .flat_map { |path, found| found.map { |comment| Credits::Said.new(path:, line: comment.line, copied: files.copied?(path), reading: @terms.read(comment.lines)) } }
      Credits.new(component:, said:, version: component.pin && @archives.version(component.pin), unmatched: files.unmatched(comments.map(&:first)))
    end

    # The comments of each file of +component+'s archive, by the file's path
    # in it, or, for a bundled gem, in the gem's folder.
    private def comments(component)
      return @archives.comments(component.pin) unless component.gem_dir

      folder = "#{BUNDLED}/#{File.basename(component.gem_dir)}/"
      @archives.comments(RUBY).filter_map { |path, found| [path.delete_prefix(folder), found] if path.start_with?(folder) }
    end
  end
end
