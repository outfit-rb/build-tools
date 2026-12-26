# frozen_string_literal: true

require_relative "../../lib/outfit/license_policy"

class LicenseAudit
  # What the source files of one component say of copyright and terms, for
  # the ruby's notices, and where that differs from what the license map
  # says of the component.
  class Credits
    # A comment, by the path of its file and its first line there, what it
    # says (Terms::Reading), and whether a ruby holds the file as it is.
    Said = Data.define(:path, :line, :copied, :reading) do
      def to_s
        "#{path}:#{line}"
      end
    end

    # Something the map doesn't account for: the rule it breaks, where, and
    # the words that say how.
    Problem = Data.define(:rule, :path, :message)

    # The most of a comment's words that a Problem quotes.
    QUOTED = 300

    # +said+ is what the comments of +component+'s files say, +version+ the
    # version of its pin, or nil when it has none, and +unmatched+ the
    # patterns of its files that match none.
    def initialize(component:, said:, version:, unmatched:)
      @component = component
      @said = said
      @version = version
      @unmatched = unmatched
    end

    # Each statement of copyright in the files, by what it is under: the
    # licenses its comment gives, or what the words are that the notices
    # carry for it (Terms::Term#carry), or else the license of the part that
    # holds the file (LicenseAudit::Part), or of the component.
    def copyrights
      stated = @said.reject { |each| each.reading.copyrights.empty? }
      stated.group_by { |each| under(each) }.transform_values { |group| group.flat_map { |each| each.reading.copyrights }.uniq.sort }
    end

    # The terms whose words the files have, each once.
    def terms
      @said.flat_map { |each| each.reading.terms }.uniq
    end

    # What keeps the component's notices from being whole, or its license
    # from being true. A file that a ruby holds as it is brings its comments
    # with it, and its license is one the audit gives it by the file's path,
    # so only the files compiled into others count here.
    def problems
      compiled = @said.reject(&:copied)
      [*stale, *lacking, *compiled.filter_map { |each| unknown(each) }, *compiled.flat_map { |each| unlisted(each) }]
    end

    private def under(said)
      licenses = said.reading.licenses
      carried = said.reading.terms.find(&:carry)
      return carried.why if licenses.empty? && carried

      Outfit::LicensePolicy.all_of(licenses.empty? ? [(parts(said).first || @component).license] : licenses)
    end

    # The parts of the component that hold the file of +said+.
    private def parts(said)
      @component.legal.select { |part| part.covers?(said.path) }
    end

    # The component's version is another than its pin's, so the archive isn't
    # the source it was compiled from. A version can say more than its pin's
    # does, as Ruby's gives the revision in parentheses.
    private def stale
      return if @version.nil? || "#{@component.version} ".start_with?("#{@version} ")

      Problem.new(rule: "pin", path: @component.pin, message: "is version #{@version}, and the entry #{@component.id} is version #{@component.version}")
    end

    # A file that a pattern expects is where the archive doesn't have it, so
    # nothing would read it.
    private def lacking
      @unmatched.map { |pattern| Problem.new(rule: "files", path: pattern, message: "matches no file of the source of #{@component.id}") }
    end

    private def unknown(said)
      words = said.reading.unknown or return
      Problem.new(rule: "terms", path: said.to_s, message: "speaks of copyright or terms in words that inputs/licenses.yml's terms don't list: #{words[0, QUOTED]}")
    end

    # A license the comment gives, of which neither the component nor a part
    # that holds the file has any of the choices.
    private def unlisted(said)
      held = [@component, *parts(said)].flat_map { |each| Outfit::LicensePolicy.ids(each.license) }
      said.reading.licenses.reject { |license| Outfit::LicensePolicy.top_level(license, "OR").any? { |choice| (Outfit::LicensePolicy.ids(choice) - held).empty? } }.map do |license|
        Problem.new(rule: "license", path: said.to_s, message: "is under #{license}, which the entry #{@component.id} doesn't give it")
      end
    end
  end
end
