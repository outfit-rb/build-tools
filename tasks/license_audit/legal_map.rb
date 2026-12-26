# frozen_string_literal: true

class LicenseAudit
  # What the license map knows of Ruby's LEGAL (LicenseAudit::Legal):
  # the license of each path its legal parts name, on any platform, and
  # so the license of the terms each such path comes with, which a path
  # LEGAL lists with the very same terms (Legal#terms) shares. A path
  # whose terms are no mapped path's, or are those of mapped paths under
  # different licenses, or of paths no ruby holds, has none: a person
  # maps it.
  class LegalMap
    # A path that LEGAL lists and the map doesn't name, under +license+,
    # the license of the terms that +like+, a path the map names, comes
    # with in LEGAL.
    Recognized = Data.define(:path, :license, :like) do
      def to_s
        "Ruby's LEGAL lists #{path} under the terms of #{like}, #{license}, and inputs/licenses.yml's legal doesn't name it"
      end
    end

    # A path the map names that LEGAL no longer lists, and Ruby's source
    # no longer holds, as when Ruby moves code to another path.
    Dropped = Data.define(:path) do
      def to_s
        "inputs/licenses.yml's legal names #{path}, which Ruby's LEGAL no longer lists and Ruby's source no longer holds"
      end
    end

    # +legal+ is Ruby's LEGAL; +map+ is the license map, parsed.
    def initialize(legal, map)
      @legal = legal
      parts = map.fetch("components").flat_map { |entry| entry.fetch("legal", []) }
      @named = parts.each_with_object(Hash.new { |hash, key| hash[key] = [] }) do |part, named|
        part.fetch("paths").each { |path| named[path] << part["license"] }
      end
      @unlisted = parts.select { |part| part["unlisted"] }.flat_map { |part| part.fetch("paths") }
      @pins = map.fetch("components").map { |entry| entry.fetch("legal_sections", {}) }.reduce({}, :merge)
    end

    # The paths the map names, on any platform.
    def named
      @named.keys
    end

    # The paths of the map's parts that say LEGAL doesn't list them.
    def unlisted
      @unlisted
    end

    # The paths LEGAL lists that the map doesn't name.
    def unnamed
      @legal.paths - named
    end

    # The Recognized of +path+, a path LEGAL lists, or nil when its terms
    # are none that the map gives one license.
    def recognize(path)
      entry = @legal.entries.find { |each| each.paths.include?(path) }
      terms = @legal.terms(entry, @pins)
      found = terms && learned.fetch(terms, []).uniq(&:first)
      Recognized.new(path:, license: found.first.first, like: found.first.last) if found&.size == 1
    end

    # The license, and a path it is mapped for, of each terms that come
    # with a path the map names under one license.
    private def learned
      @learned ||= @legal.entries.each_with_object(Hash.new { |hash, key| hash[key] = [] }) do |entry, learned|
        mapped = entry.paths & named
        licenses = mapped.flat_map { |path| @named.fetch(path) }.uniq
        terms = licenses.size == 1 && licenses.first && @legal.terms(entry, @pins)
        learned[terms] << [licenses.first, mapped.first] if terms
      end
    end
  end
end
