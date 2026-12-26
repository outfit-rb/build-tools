# frozen_string_literal: true

require "fileutils"
require "yaml"
require_relative "../caller_workflows"
require_relative "exception_list"
require_relative "exception_page"

class ReleaseDocs
  # Everything that the rubies of a release may fail, skip, or lack, as
  # the docs show it: a page of the docs' that this writes whole, and
  # regions of other pages, each with one platform's examples of
  # ruby/spec, between two comments that name the platform:
  #
  #   <!-- ruby-spec-examples: android -->
  #   <!-- /ruby-spec-examples: android -->
  #
  # It comes from the build-tools that built the release: from the alibis
  # of its list of what the rubies may fail, skip, or lack
  # (RubySpec::Exceptions), each of which holds a group of the list whole,
  # with the reason and its evidence. A build-tools from before the alibis
  # had the reasons in a file of exceptions, and one from before that file,
  # in lists of examples, a file for each platform. All are read as data,
  # and none of that build-tools' code runs.
  class Exceptions
    # A region, with the name of its platform, from its first comment to
    # its last.
    REGION = %r{^<!-- ruby-spec-examples: (?<name>[\w-]+) -->\n.*?^<!-- /ruby-spec-examples: \k<name> -->$}m

    # The workflow of a repository that releases rubies, whose calls of
    # build-tools' workflows pin the build-tools that builds them.
    WORKFLOW = ".github/workflows/ci.yml"

    # Where build-tools keeps its list and the list's alibis, and where it
    # kept the file and the lists from before them.
    PARENT = "tasks/ruby_spec"
    ALLOWED = "allowed.yml"
    ALIBIS = ".config/alibi/ruby-spec-allowed.kdl"
    FILE = "exceptions.yml"
    LISTS = "failing"

    # An alibi in a file that Alibi wrote, and each text of several lines in
    # it, by its name. Alibi writes a file one way, and refuses one that
    # anything else changed.
    ALIBI = /^alibi .*?^\}$/m
    TEXT = /^ {4}(?<name>\w+) #+"""\n(?<text>.*?)^ {8}"""#+$/m

    # The regions of +text+.
    def self.regions(text) = text.to_enum(:scan, REGION).map { Regexp.last_match(0) }

    # +text+ without its regions, whose text shows nothing of a release
    # that ReleaseDocs::Rules is to find.
    def self.outside(text) = text.gsub(REGION, "")

    # The exceptions of the build-tools, the Repository +tools+, that the
    # +release+ of +releases+, a Repository, pins at its tag, or none
    # to show when that build-tools can't be found, so that the rest of the
    # docs still follows the release. Says on +out+ what it asks GitHub
    # before each request, and why it found none.
    def self.read(releases:, tools:, release:, out:)
      commit = pin(Source.new(releases, out).text(WORKFLOW, release.tag))
      new(reasons(Source.new(tools, out), commit), repository: releases.name, release:)
    rescue Unpinned, GitHubAPI::NotFound => e
      out.puts "::warning::The docs keep the lists of what the rubies fail, skip, or lack as they are, since the build-tools of #{releases.name} #{release.tag} can't be found: #{e.message.lines.first.chomp}"
      new(nil)
    end

    # What the alibis in the text +kdl+ excuse, in the form of the file
    # before them: the reasons, each with its evidence, a URL a line, and
    # the group of exceptions that it is the snippet of.
    def self.excused(kdl)
      kdl.scan(ALIBI).map do |alibi|
        texts = alibi.scan(TEXT).to_h
        group = YAML.safe_load(texts.fetch("snippet")).values.first
        group.merge("because" => texts.fetch("reason").split.join(" "), "evidence" => texts.fetch("evidence").split)
      end
    end

    # A workflow whose text pins no one build-tools.
    class Unpinned < StandardError; end

    # The commit of build-tools that the calls of its workflows in +text+
    # pin, whichever workflows they are: a release can gather rubies that
    # earlier runs built, and call no rubies.yml. The pin watch moves every
    # call at once, so two commits don't tell which one built the rubies.
    private_class_method def self.pin(text)
      commits = CallerWorkflows.new({ WORKFLOW => text }).pins.map(&:first).uniq
      raise Unpinned, "#{WORKFLOW} calls its workflows at #{commits.empty? ? 'no commit' : commits.join(' and ')}" unless commits.one?

      commits.first
    end

    # What build-tools allowed at +commit+: the reasons, each with its
    # evidence and, in groups by the platforms they are of, the exceptions
    # that rest on it. The file and the lists of a build-tools from before
    # the alibis come out in the same form; nil for one that has none of
    # them.
    private_class_method def self.reasons(source, commit)
      names = source.names(PARENT, commit)
      return excused(source.text(ALIBIS, commit)) if names.include?(ALLOWED)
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

    # +reasons+ is what build-tools allowed, or nil when there is nothing to
    # show, and +release+ the Release of +repository+, by its name, whose
    # rubies it is of.
    def initialize(reasons, repository: nil, release: nil)
      @list = reasons && ExceptionList.new(reasons)
      @repository = repository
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
        @list ? "<!-- ruby-spec-examples: #{name} -->\n#{body(name)}<!-- /ruby-spec-examples: #{name} -->" : region
      end
    end

    # Writes the page at +path+, and returns whether that changed it. With
    # no reasons to show, leaves it as it is.
    def write(path)
      return false unless @list
      return false if File.exist?(path) && File.read(path, encoding: Encoding::UTF_8) == page

      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, page)
      true
    end

    # The page's text.
    private def page = ExceptionPage.new(@list, repository: @repository, release: @release).to_s

    # What fills the region of the platform +name+.
    private def body(name)
      examples = @list.select { |platforms| platforms.include?(name) }.to_markdown(%w[examples])
      "\n#{examples.empty? ? "Nothing is listed for this platform.\n" : examples}\n"
    end
  end
end
