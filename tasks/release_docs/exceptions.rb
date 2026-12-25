# frozen_string_literal: true

require "fileutils"
require "yaml"

class ReleaseDocs
  # Everything that the rubies of a release may fail, skip, or lack, as
  # the docs show it: a page of the docs' that this writes whole, and
  # regions of other pages, each with one platform's examples of
  # ruby/spec, between two comments that name the platform:
  #
  #   <!-- ruby-spec-examples: android -->
  #   <!-- /ruby-spec-examples: android -->
  #
  # It comes from the build-tools that built the release: from its file
  # of exceptions (RubySpec::Exceptions), or, for a build-tools from
  # before the file, from the lists of examples that it had, a file for
  # each platform. Both are read as YAML, and none of that build-tools'
  # code runs.
  class Exceptions
    # A region, with the name of its platform, from its first comment to
    # its last.
    REGION = %r{^<!-- ruby-spec-examples: (?<name>[\w-]+) -->\n.*?^<!-- /ruby-spec-examples: \k<name> -->$}m

    # The workflow of a repository that releases rubies, whose call of
    # rubies.yml pins the build-tools that builds them.
    WORKFLOW = ".github/workflows/ci.yml"

    # That call, with the commit it pins.
    CALL = %r{uses: outfit-rb/build-tools/\.github/workflows/rubies\.yml@(?<commit>\h{40})}

    # Where build-tools keeps the file, and where it kept the lists.
    PARENT = "tasks/ruby_spec"
    FILE = "exceptions.yml"
    LISTS = "failing"

    # The page's heading for each platform, by the name the file gives it.
    HEADINGS = {
      "macos" => "macOS",
      "linux" => "glibc Linux",
      "linux-musl" => "musl Linux",
      "windows" => "Windows",
      "ios" => "iOS",
      "android" => "Android",
    }.freeze

    # The regions of +text+.
    def self.regions(text) = text.to_enum(:scan, REGION).map { Regexp.last_match(0) }

    # +text+ without its regions, whose text shows nothing of a release
    # that ReleaseDocs::Rules is to find.
    def self.outside(text) = text.gsub(REGION, "")

    # The exceptions of the build-tools, the Repository +tools+, that the
    # release +tag+ of +releases+, a Repository, pins at that tag. Says on
    # +out+ what it asks GitHub before each request.
    def self.read(releases:, tools:, tag:, out:)
      commit = Source.new(releases, out).text(WORKFLOW, tag)[CALL, :commit]
      raise Error, "#{releases.name} #{tag}'s #{WORKFLOW} calls no rubies.yml of outfit-rb/build-tools at a commit" unless commit

      new(reasons(Source.new(tools, out), commit), release: "[#{releases.name} #{tag}](https://github.com/#{releases.name}/releases/tag/#{tag})")
    end

    # What the file at +commit+ holds: the reasons, each with its evidence
    # and, in groups by the platforms they are of, the exceptions that rest
    # on it. The lists of a build-tools from before the file come out in the
    # same form; nil for one that has neither.
    private_class_method def self.reasons(source, commit)
      names = source.names(PARENT, commit)
      return YAML.safe_load(source.text("#{PARENT}/#{FILE}", commit)) if names.include?(FILE)
      return unless names.include?(LISTS)

      lists = source.names("#{PARENT}/#{LISTS}", commit).filter_map { |name| name[/\A([\w-]+)\.yml\z/, 1] }
      lists.flat_map do |name|
        list = YAML.safe_load(source.text("#{PARENT}/#{LISTS}/#{name}.yml", commit))
        list.map { |reason| reason.merge("exceptions" => [{ "platforms" => [name], "examples" => reason.fetch("examples") }]) }
      end
    end

    # The files of a Repository at one commit or tag, as GitHub's API
    # gives them.
    Source = Data.define(:repository, :out) do
      # What GitHub says is at +path+ at +ref+.
      def get(path, ref)
        out.puts "Reading #{path} of #{repository.name} at #{ref}"
        repository.github.get("contents/#{path}", ref:)
      end

      # The names in the folder at +path+ at +ref+.
      def names(path, ref) = get(path, ref).map { |entry| entry.fetch("name") }

      # The text of the file at +path+ at +ref+. GitHub leaves out the
      # content of a file over 1 MB.
      def text(path, ref)
        file = get(path, ref)
        raise Error, "GitHub gives no content of #{repository.name}' #{path} at #{ref}" unless file["encoding"] == "base64"

        file.fetch("content").unpack1("m").force_encoding(Encoding::UTF_8)
      end
    end

    # +reasons+ is what the file holds, or nil when there is nothing to
    # show, and +release+ a link to the release whose rubies it is of.
    def initialize(reasons, release: nil)
      @reasons = reasons
      @release = release
    end

    # +text+ with each region filled with its platform's examples. With no
    # reasons to show, each region stays as it is in +original+, the page
    # before it was rewritten.
    def fill(text, original:)
      kept = Exceptions.regions(original)
      text.gsub(REGION) do
        name = Regexp.last_match(:name)
        region = kept.shift
        @reasons ? "<!-- ruby-spec-examples: #{name} -->\n#{body(name)}<!-- /ruby-spec-examples: #{name} -->" : region
      end
    end

    # Writes the page at +path+, and returns whether that changed it. With
    # no reasons to show, leaves it as it is.
    def write(path)
      return false unless @reasons
      return false if File.exist?(path) && File.read(path, encoding: Encoding::UTF_8) == page

      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, page)
      true
    end

    # The page: every exception, under a heading for each platform.
    private def page
      groups = @reasons.flat_map { |reason| reason.fetch("exceptions") }
      sections = (HEADINGS.keys | groups.flat_map { |group| group.fetch("platforms") }).map do |name|
        "## #{HEADINGS.fetch(name, name)}\n\n#{explained(name, %w[examples methods])}"
      end
      <<~MARKDOWN + sections.join("\n")
        <!-- docs.yml of outfit-rb/build-tools writes this page whole, so its next run undoes an edit made here. -->

        # What the rubies fail, skip, or lack

        These are the examples of [ruby/spec](https://github.com/ruby/spec) that each platform's rubies of #{@release} may fail or skip, and the methods that they define and don't implement, each with its reason.

      MARKDOWN
    end

    # What fills the region of the platform +name+.
    private def body(name)
      "\n#{explained(name, %w[examples])}\n"
    end

    # Each reason for which the platform +name+ has exceptions of +kinds+:
    # what the reason says, its evidence, and each exception with its
    # sentence.
    private def explained(name, kinds)
      parts = @reasons.filter_map do |reason|
        groups = reason.fetch("exceptions").select { |group| group.fetch("platforms").include?(name) }
        listed = kinds.product(groups).flat_map { |kind, group| group.fetch(kind, {}).map { |each, sentence| "- #{code(each)}: #{sentence}\n" } }
        next if listed.empty?

        evidence = reason.fetch("evidence").map { |url| "<#{url}>" }.join(", ")
        ["#{reason.fetch('because').strip}\n", *("Only on some computers or in some runs.\n" if reason["varies"]), "Evidence: #{evidence}\n", listed.join].join("\n")
      end
      parts.empty? ? "Nothing is listed for this platform.\n" : parts.join("\n")
    end

    # +text+ as a Markdown code span, whose fence is longer than any run
    # of backticks in the text.
    private def code(text)
      runs = text.scan(/`+/)
      return "`#{text}`" if runs.empty?

      fence = "`" * (runs.map(&:size).max + 1)
      "#{fence} #{text} #{fence}"
    end
  end
end
