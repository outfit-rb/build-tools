# frozen_string_literal: true

# SPDX-FileComment: Adapted from tasks/license_audit/cli.rb on Fledge's
#   spike/permissive branch (58edf27d27912d062ccfa5c4960533a220c9eb24).
require "fileutils"
require "json"
require "optparse"
require "yaml"
require_relative "../download_cache"
require_relative "../ruby_source"

class LicenseAudit
  # The command line:
  #
  #   ruby tasks/license_audit.rb --platform PLATFORM [--opt-in] --tree DIR [--out DIR] [--write] [--expect FILE]
  #   ruby tasks/license_audit.rb --platform PLATFORM [--opt-in] --sources DIR [--tree DIR] [--version VERSION]
  #
  # The first audits the tree, prints what it found, writes the SBOM and
  # NOTICES into --out (and with --write into the tree's notices/), and
  # exits 1 on any violation, or, with --expect, on any difference from
  # the violations that file lists. The second writes the platform's
  # source bundle into DIR: with --tree, the tree's notices/sources/, and
  # without, the sources the pins name, which a ruby that holds LGPL code
  # linked into a program can't do without (SourceBundle#write). With
  # --opt-in, the tree is the platform's
  # opt-in ruby, and the bundle that ruby's. The bundle's file name has
  # the Ruby version that --version gives, or else the one the pins name.
  #
  # The audit reads the pins +pins+ (inputs/sources.yml), and its notices
  # take Ruby's LEGAL from the source of Ruby they pin, which it finds in
  # the download cache +downloads+ or downloads there. It reads compiled
  # files with +readers+ (LicenseAudit.readers).
  class CLI
    def initialize(arguments, out: $stdout, pins: SOURCES, downloads: DownloadCache.folder, readers: LicenseAudit.readers)
      @arguments = arguments.dup
      @out = out
      @options = {}
      @pins = pins
      @downloads = downloads
      @readers = readers
    end

    def call
      parse
      return sources if @options[:sources]

      audit
    end

    private def parse
      OptionParser.new do |parser|
        parser.on("--platform NAME") { |value| @options[:platform] = value }
        parser.on("--opt-in") { @options[:opt_in] = true }
        parser.on("--tree DIR") { |value| @options[:tree] = value }
        parser.on("--out DIR") { |value| @options[:out] = value }
        parser.on("--write") { @options[:write] = true }
        parser.on("--expect FILE") { |value| @options[:expect] = value }
        parser.on("--sources DIR") { |value| @options[:sources] = value }
        parser.on("--version VERSION") { |value| @options[:version] = value }
      end.parse!(@arguments)
      raise OptionParser::MissingArgument, "--platform" unless @options[:platform]
    end

    private def version
      @options[:version] || ReleaseName.ruby_version(YAML.safe_load_file(@pins))
    end

    private def sources
      bundle = SourceBundle.new(platform: @options.fetch(:platform), sources: @pins, downloads: @downloads, opt_in: opt_in?)
      path = bundle.write(@options.fetch(:sources), version:, ruby: @options[:tree])
      @out.puts(path ? "Wrote #{path}" : "#{@options.fetch(:platform)} ships no LGPL library")
      0
    end

    private def audit
      tree = @options.fetch(:tree) { raise OptionParser::MissingArgument, "--tree" }
      origin = LicenseAudit.origin
      pins = YAML.safe_load_file(@pins)
      source = source(pins.fetch("ruby"))
      legal = RubySource.legal(source)
      audit = LicenseAudit.new(platform: @options.fetch(:platform), tree:, sources: @pins, outfit: origin.commit, opt_in: opt_in?, readers: @readers, legal:,
        source:, code: Code.new(map: YAML.safe_load_file(MAP), sources: pins, fetch: method(:source)))
      report = audit.call
      notices = Notices.new(report, origin:, map: audit.map, version: audit.ruby_version, legal:)
      outputs = { "sbom.spdx.json" => "#{JSON.pretty_generate(Spdx.new(report, origin:, texts: Texts.new(audit.map, legal:)).to_h)}\n", "NOTICES.txt" => notices.text }
      write(outputs, @options[:out]) if @options[:out]
      write(outputs, File.join(report.tree, "notices")) if @options[:write]
      summarize(report)
      verdict(LicenseAudit.problems(report, notices))
    end

    # The archive of source that +pin+ pins.
    private def source(pin)
      DownloadCache.new(@downloads).fetch(pin.fetch("url"), pin.fetch("sha256"), mirrors: pin.fetch("mirrors", []))
    end

    private def opt_in?
      @options.fetch(:opt_in, false)
    end

    private def write(outputs, directory)
      FileUtils.mkdir_p(directory)
      outputs.each { |name, content| File.write(File.join(directory, name), content) }
    end

    private def summarize(report)
      present = report.present
      @out.puts "#{report.platform}: #{report.owners.size} files, #{report.binaries.size} compiled, #{present.size} components " \
        "(#{present.count(&:gem_dir)} gems)"
      present.reject(&:gem_dir).each { |component| @out.puts "  #{component.id} #{component.version}: #{component.license}" }
      report.unmapped.each { |found| @out.puts "TO MAP: #{found}" }
    end

    private def verdict(violations)
      if @options[:expect]
        expected = Array(YAML.safe_load_file(@options[:expect]))
        unexpected = violations.reject { |violation| expected.any? { |line| violation.start_with?(line) } }
        unmet = expected.reject { |line| violations.any? { |violation| violation.start_with?(line) } }
        violations.each { |violation| @out.puts "expected: #{violation}" unless unexpected.include?(violation) }
        unexpected.each { |violation| @out.puts "VIOLATION: #{violation}" }
        unmet.each { |line| @out.puts "EXPECTED BUT NOT FOUND: #{line}" }
        return (unexpected.empty? && unmet.empty?) ? 0 : 1
      end
      violations.each { |violation| @out.puts "VIOLATION: #{violation}" }
      @out.puts(violations.empty? ? "The ruby meets the license policy." : "#{violations.size} violations.")
      violations.empty? ? 0 : 1
    end
  end
end
