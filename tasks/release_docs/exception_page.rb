# frozen_string_literal: true

require_relative "../release_name"

class ReleaseDocs
  # The page of a release's exceptions (Exceptions), for a person who looks
  # up a platform: what being listed means, how much each platform has,
  # and then each platform's list. What every platform shares is there
  # once, or a reader would meet it under each name.
  #
  # Each sentence has to stay true of a later release, whose file may have
  # methods or not, and of an earlier one, whose check let an example that
  # skips itself through though its file didn't list it.
  class ExceptionPage
    # The page's heading for each platform, by the name the file gives it.
    HEADINGS = {
      "macos" => "macOS",
      "linux" => "glibc Linux",
      "linux-musl" => "musl Linux",
      "windows" => "Windows",
      "ios" => "iOS",
      "visionos" => "visionOS",
      "android" => "Android",
    }.freeze

    # The heading over what all of them share.
    EVERY = "Every platform"

    # +list+ is an ExceptionList, and +release+ the Release of
    # +repository+, by its name, whose rubies it is of.
    #
    # A platform whose rubies a release holds only when its repository asks
    # for them is on the page of a release that holds them, and on no other.
    def initialize(list, repository:, release:)
      absent = ReleaseName::ASKED_FOR.reject { |platform| release.holds?([[ReleaseName.platform(platform), ".tar.gz"]]) }
      @names = HEADINGS.keys - absent
      @shared = list.select { |platforms| shared?(platforms) }
      @lists = ((@names | list.platforms) - absent).to_h do |name|
        [HEADINGS.fetch(name, name), list.select { |platforms| platforms.include?(name) && !shared?(platforms) }]
      end
      @kinds = ExceptionList::KINDS.keys.select { |kind| kind == "examples" || list.count(kind).positive? }
      @repository = repository
      @release = release
    end

    # The comment for whoever edits the page comes after the opening, and
    # the title and the opening have no link or slash, since RDoculous
    # describes a page to search engines by its first words that come after
    # the last slash before a period.
    def to_s
      <<~MARKDOWN
        # Exceptions to Ruby's specs

        Ruby's specs describe how Ruby behaves, in examples that a program can run. This page lists the examples that each platform's rubies may fail, with the reason for each. A ruby that fails any other example isn't released.

        <!-- docs.yml of outfit-rb/build-tools writes this page whole, so its next run undoes an edit made here. -->

        The specs are those [in Ruby #{@release.version}'s source](https://github.com/ruby/ruby/tree/v#{@release.version}/spec/ruby), a copy of the project [ruby/spec](https://github.com/ruby/spec). The rubies are those of [#{@repository} #{@release.tag}](https://github.com/#{@repository}/releases/tag/#{@release.tag}). A platform's default ruby and its opt-in ruby have the same list.#{' The examples that every platform shares have a list of their own.' unless @shared.empty?}

        #{counts}
        ## What is listed

        An example is listed when a ruby may fail it, or when it may skip itself because it can't check anything there. The reason says what keeps it from passing. That can be the way the example checks a method, such as by starting another program, so an example can be listed though the method it is named for works.

        The word before an example's colon is its folder in the specs, such as `core` for Ruby's core classes. The rest is its description.
        #{"\nA method is listed when Ruby defines it and the platform's rubies don't implement it.\n" if @kinds.include?('methods')}
        ## What isn't listed

        The specs leave some examples out on a platform, and some examples skip themselves. Not all of those are listed. Among the ones left out are examples of methods that Ruby doesn't implement there, such as `Process.fork` on Windows. Such a method raises `NotImplementedError` when you call it, and `respond_to?` returns `false` for it. [Rubies](rubies.md) says how else a ruby differs on each platform.

        #{sections.map { |heading, list| "## #{heading}\n\n#{list}" }.join("\n").chomp}
      MARKDOWN
    end

    # Whether +platforms+ are all those that the release has rubies for.
    private def shared?(platforms) = (@names - platforms).empty?

    # How many exceptions of each kind each list has.
    private def counts
      lists = @shared.empty? ? @lists : { EVERY => @shared, **@lists }
      rows = lists.map { |heading, list| [link(heading), *@kinds.map { |kind| list.count(kind) }] }
      [["Platform", *@kinds.map(&:capitalize)], ["-", *@kinds.map { "-" }], *rows].map { |row| "| #{row.join(' | ')} |\n" }.join
    end

    # What goes under each heading.
    private def sections
      nothing = "Nothing is listed for this platform#{" but what #{link(EVERY, 'every platform')} has" unless @shared.empty?}.\n"
      platforms = @lists.transform_values { |list| list.empty? ? nothing : list.to_markdown }
      @shared.empty? ? platforms : { EVERY => @shared.to_markdown, **platforms }
    end

    # A link to +heading+ on the page.
    private def link(heading, text = heading) = "[#{text}](##{heading.downcase.tr(' ', '-')})"
  end
end
