# frozen_string_literal: true

require "json"

class Parity
  # What the probe reports, read, made comparable across two runs, and
  # compared: every fact that differs, and whether JUSTIFIED explains
  # each difference.
  module Reports
    # The JSON report in a probe's standard output.
    def self.report(output)
      line = output.lines.reverse.find { |candidate| candidate.start_with?("FLEDGE-PARITY ") }
      raise "the probe printed no report:\n#{output}" unless line

      JSON.parse(line.delete_prefix("FLEDGE-PARITY "))
    end

    # +report+ with every path it names relative to a placeholder: <app>
    # (the probe's own folder), <project> (its project's root, when that is
    # another), <prefix>, <home>, <user-gems> (RubyGems' Gem.user_dir, the
    # person's own gems wherever XDG_DATA_HOME puts them), and <work>
    # (+work+), with backslashes as slashes.
    def self.normalize(report, work:)
      paths = report.fetch("paths")
      tokens = { paths.fetch("project", paths.fetch("app")) => "<project>" }
      tokens[paths.fetch("app")] = "<app>"
      tokens[paths.fetch("user_dir")] = "<user-gems>" if paths.key?("user_dir")
      tokens.merge!(paths.fetch("prefix") => "<prefix>", paths.fetch("home") => "<home>", work => "<work>")
      replacements = tokens.flat_map { |path, token| variants(path).map { |variant| [variant, token] } }.sort_by { |path, _| -path.size }
      rewrite(report.except("paths"), replacements)
    end

    def self.variants(path)
      [path, path.tr("\\", "/"), File.realpath(path).tr("\\", "/")].uniq
    rescue SystemCallError
      [path, path.tr("\\", "/")].uniq
    end

    def self.rewrite(value, replacements)
      case value
      when String then replacements.reduce(value.tr("\\", "/")) { |text, (path, token)| text.gsub(path.tr("\\", "/"), token) }
      when Array then value.map { |element| rewrite(element, replacements) }
      when Hash then value.to_h { |key, element| [rewrite(key, replacements), rewrite(element, replacements)] }
      else value
      end
    end

    # A fact as a list of strings to compare: each element of an Array, in
    # order, each KEY=VALUE of a Hash, sorted, or the one value of anything
    # else. A Hash's order is how the environment happened to be built (the
    # launcher puts the person's variables back after Ruby boots, and
    # Bundler adds its own), not something Ruby promises an app.
    def self.elements(value)
      case value
      when Array then value.map { |element| JSON.generate(element) }
      when Hash then value.map { |key, element| "#{JSON.generate(key)}=#{JSON.generate(element)}" }.sort
      else [JSON.generate(value)]
      end
    end

    # The facts that differ between two normalized reports, for the script
    # check or, with +check+ :bundle, the gem-shaped one. A difference is
    # justified when every element found on one side only is explained by
    # some justification for that fact, and the elements both sides share
    # come in the same order, and each justification that pairs elements
    # (Justification#paired?) pairs those it explains.
    def self.compare(reference, app, platform:, check: :script)
      revisions_differ = ruby_revision(reference) != ruby_revision(app)
      (reference.keys | app.keys).filter_map do |fact|
        expected = elements(reference[fact])
        actual = elements(app[fact])
        next if expected == actual

        only_in_reference = expected - actual
        only_in_app = actual - expected
        applicable = JUSTIFIED.select { |candidate| candidate.applies?(fact, platform, check, revisions_differ:) }
        explained = only_in_reference.map { |element| [element, :reference, applicable.find { |candidate| candidate.explains?(element, :reference) }] } +
          only_in_app.map { |element| [element, :app, applicable.find { |candidate| candidate.explains?(element, :app) }] }
        used = explained.map(&:last)
        justified = !used.empty? && used.none?(&:nil?) && (expected - only_in_reference) == (actual - only_in_app) && paired?(explained)
        Difference.new(fact:, only_in_reference:, only_in_app:, justifications: justified ? used.compact.uniq : [])
      end
    end

    # The revision of Ruby's source that +report+'s Ruby was built from,
    # as its RUBY_DESCRIPTION gives it ("ruby 4.1.0dev (2026-12-01 master
    # 9edafa91ca) ..."), or nil where it names none.
    def self.ruby_revision(report)
      report["RUBY_DESCRIPTION"].to_s[/\(\S+ (?:master|revision) (\h+)\)/, 1]
    end

    # Whether each justification in +explained+ (element, side, and
    # justification, for each element found on one side only) that pairs
    # elements captures the same from the reference's as from the app's.
    def self.paired?(explained)
      explained.group_by(&:last).all? do |justification, entries|
        next true unless justification&.paired?

        sides = entries.group_by { |_, side, _| side }
        captured = %i[reference app].map do |side|
          sides.fetch(side, []).map { |element, _, _| justification.captures(element, side).to_a }.sort
        end
        captured.first == captured.last
      end
    end
  end
end
