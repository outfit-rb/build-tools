# frozen_string_literal: true

require "open3"
require_relative "lint_files"

# What the fast check before a push (bin/check, rake check;
# CONTRIBUTING.md, "Committing to the trunk") reads from git: the commits about to
# be pushed, which of them git parses no Provenance trailer in, and the
# files they and the working tree change, which decide what it lints.
# The commits are those since the base: the commit named, or else where
# HEAD left its upstream, or else origin/trunk. With none of these
# known, nothing says which commits are about to be pushed, so the check
# stops and asks for the base instead of reading the last commit alone,
# which would pass a push whose earlier commits it never read.
class FastCheck
  # Raised for a base that names no commit, and when none is known.
  class Error < StandardError; end

  # The trailer every commit carries (CONTRIBUTING.md), as git parses it.
  TRAILER = "Provenance"
  # Its value.
  PROVENANCE = "requested"
  # The files Steep and the RBS checks read.
  TYPED = %r{\A(?:lib/|sig/|Steepfile\z)}
  # The files RDoc's coverage counts (Rakefile, RDoc::Task).
  DOCUMENTED = LintFiles::DOCUMENTED
  # The files that change what RuboCop asks of every file: its
  # configuration, and the lockfile that pins it and its plugins.
  RESTYLING = /\A(?:\.rubocop.*\.yml|Gemfile\.lock)\z/
  # The refs tried, in order, for a base no one names.
  BASES = %w[@{upstream} origin/trunk].freeze

  # A check of the repository at +root+, of the commits since +base+
  # (a commit or ref), or since BASES' first.
  def initialize(root:, base: nil)
    @root = root
    @named = base
  end

  # The commit the commits checked sit on. Raises Error when none is
  # named and BASES names none.
  def base
    @base ||= if @named
      merge_base(@named) or raise Error, "#{@named} names no commit"
    else
      BASES.lazy.filter_map { |ref| merge_base(ref) }.first or
        raise Error, "no base to check the commits since: this checkout has none of #{BASES.join(', ')}; pass the base, as bin/check BASE"
    end
  end

  # The commits checked, newest first.
  def commits
    @commits ||= git("rev-list", "#{base}..HEAD").split
  end

  # The commits checked whose message git parses no Provenance:
  # requested trailer in.
  def unmarked
    commits.reject do |commit|
      git("log", "-n1", "--format=%(trailers:key=#{TRAILER},valueonly,unfold)", commit).lines.map(&:strip).include?(PROVENANCE)
    end
  end

  # What is wrong with the unmarked +commit+, and how to fix it.
  def problem(commit)
    subject = git("log", "-n1", "--format=%s", commit).strip
    "commit #{commit[0, 12]} (#{subject}) has no \"#{TRAILER}: #{PROVENANCE}\" trailer that git parses: " \
      "put it in the message's last paragraph, with no blank line between it and the Co-Authored-By line, " \
      "and reword the commit before the push (git commit --amend, for the last one)"
  end

  # The files, relative to the root, that the commits checked and the
  # working tree change, sorted: those a change deletes, and a renamed
  # file's old path as well as its new one, since a check that reads a
  # file it no longer finds is one the change reaches. A new file git
  # does not track yet counts: the gate's rake tasks read git ls-files,
  # and run after a push of the file, so a lint that skipped it here
  # would first meet it there.
  def changed
    @changed ||= (git("diff", "--name-only", "--no-renames", "-z", base).split("\0") +
      git("ls-files", "--others", "--exclude-standard", "-z").split("\0")).uniq.sort
  end

  # The changed files that are still there, for a lint that reads each.
  def present
    changed.select { |path| File.exist?(File.join(@root, path)) }
  end

  # Whether a changed file is one Steep or the RBS checks read.
  def typed? = touches?(TYPED)

  # Whether a changed file is one RDoc's coverage counts.
  def documented? = touches?(DOCUMENTED)

  # Whether a change can change what RuboCop finds in files it does not
  # touch, so that RuboCop inspects every file.
  def restyled? = touches?(RESTYLING)

  # The changed files among +targets+, the files a lint reads.
  def among(targets)
    changed & targets
  end

  private def touches?(pattern)
    changed.any? { |path| path.match?(pattern) }
  end

  private def merge_base(ref)
    git?("merge-base", ref, "HEAD")&.strip
  end

  private def git(*, stdin: nil)
    git?(*, stdin:) or raise Error, "git #{[*].join(' ')} failed in #{@root}"
  end

  private def git?(*, stdin: nil)
    out, _err, status = Open3.capture3("git", *, chdir: @root, stdin_data: stdin.to_s)
    out if status.success?
  end
end
