# frozen_string_literal: true

require "yaml"

class ReleaseDocs
  # The regions of the docs that list the examples of ruby/spec that a
  # platform's ruby may fail or skip, each between two comments that name
  # the platform's list:
  #
  #   <!-- ruby-spec-examples: android -->
  #   <!-- /ruby-spec-examples: android -->
  #
  # What fills them comes from the lists in tasks/ruby_spec/failing/
  # (RubySpec::Failing) of the build-tools that built the release the docs
  # show. It reads the lists as YAML, and runs none of that release's code.
  class Examples
    # A region, with the name of its list, from its first comment to its
    # last.
    REGION = %r{^<!-- ruby-spec-examples: (?<name>[\w-]+) -->\n.*?^<!-- /ruby-spec-examples: \k<name> -->$}m

    # The workflow of a repository that releases rubies, whose call of
    # rubies.yml pins the build-tools that builds them.
    WORKFLOW = ".github/workflows/ci.yml"

    # That call, with the commit it pins.
    CALL = %r{uses: outfit-rb/build-tools/\.github/workflows/rubies\.yml@(?<commit>\h{40})}

    # Where build-tools keeps its lists, and the folder's parent.
    PARENT = "tasks/ruby_spec"
    FOLDER = "#{PARENT}/failing".freeze

    # The regions of +text+.
    def self.regions(text) = text.to_enum(:scan, REGION).map { Regexp.last_match(0) }

    # +text+ without its regions, whose text shows nothing of a release
    # that ReleaseDocs::Rules is to find.
    def self.outside(text) = text.gsub(REGION, "")

    # The lists of the build-tools, the Repository +tools+, that the
    # release +tag+ of +releases+, a Repository, pins at that tag. Says on
    # +out+ what it asks GitHub before each request.
    def self.read(releases:, tools:, tag:, out:)
      commit = Source.new(releases, out).text(WORKFLOW, tag)[CALL, :commit]
      raise Error, "#{releases.name} #{tag}'s #{WORKFLOW} calls no rubies.yml of outfit-rb/build-tools at a commit" unless commit

      new(lists(Source.new(tools, out), commit))
    end

    # Each list at +commit+, by its name: its facts, each with its
    # examples; nil for a build-tools that has no folder of lists.
    private_class_method def self.lists(source, commit)
      return unless source.get(PARENT, commit).any? { |entry| entry["name"] == File.basename(FOLDER) && entry["type"] == "dir" }

      names = source.get(FOLDER, commit).filter_map { |entry| entry.fetch("name")[/\A([\w-]+)\.yml\z/, 1] }
      names.to_h { |name| [name, YAML.safe_load(source.text("#{FOLDER}/#{name}.yml", commit))] }
    end

    # The files of a Repository at one commit or tag, as GitHub's API
    # gives them.
    Source = Data.define(:repository, :out) do
      # What GitHub says is at +path+ at +ref+.
      def get(path, ref)
        out.puts "Reading #{path} of #{repository.name} at #{ref}"
        repository.github.get("contents/#{path}", ref:)
      end

      # The text of the file at +path+ at +ref+. GitHub leaves out the
      # content of a file over 1 MB.
      def text(path, ref)
        file = get(path, ref)
        raise Error, "GitHub gives no content of #{repository.name}' #{path} at #{ref}" unless file["encoding"] == "base64"

        file.fetch("content").unpack1("m").force_encoding(Encoding::UTF_8)
      end
    end

    # +lists+ holds each list's facts by its name, or is nil when there
    # are none to fill a region with.
    def initialize(lists)
      @lists = lists
    end

    # +text+ with each region filled from its list. With no lists, each
    # region stays as it is in +original+, the page before it was
    # rewritten.
    def fill(text, original:)
      kept = Examples.regions(original)
      text.gsub(REGION) do
        name = Regexp.last_match(:name)
        region = kept.shift
        @lists ? "<!-- ruby-spec-examples: #{name} -->\n#{body(name)}<!-- /ruby-spec-examples: #{name} -->" : region
      end
    end

    # What fills the region of the list +name+.
    private def body(name)
      facts = @lists.fetch(name, [])
      return "\nThe lists have no example for this platform.\n\n" if facts.empty?

      "\n#{facts.map { |fact| explained(fact) }.join("\n")}\n"
    end

    # A fact of a list: what it says, its evidence, and each example that
    # rests on it, with the example's reason.
    private def explained(fact)
      varies = "Only on some computers or in some runs.\n" if fact["varies"]
      evidence = fact.fetch("evidence").map { |url| "<#{url}>" }.join(", ")
      examples = fact.fetch("examples").map { |example, reason| "- #{code(example)}: #{reason}\n" }.join
      ["#{fact.fetch('because').strip}\n", *varies, "Evidence: #{evidence}\n", examples].join("\n")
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
