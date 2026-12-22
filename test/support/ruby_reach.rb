# frozen_string_literal: true

require "open3"

# The files that rubies.yml runs, and every file that one of them runs,
# loads, or names in its code: the tracked files whose paths stand in
# the text of a file already found, comments aside, and what its Ruby
# requires by a relative path. It finds neither a path that code puts
# together from parts nor a file at the root, whose bare name, such as
# README.md, may be that of a file inside a ruby.
class RubyReach
  START = ".github/workflows/rubies.yml"

  # What may be a path in the text of a workflow, a script, or Ruby.
  PATH = %r{\.?[\w-]+(?:/[\w.-]+)+}

  def self.tracked(root)
    Open3.capture2("git", "-C", root, "ls-files", "-z").first.split("\0")
  end

  def initialize(root)
    @root = root
    @tracked = self.class.tracked(root).to_h { |file| [file, true] }
  end

  def files
    found = []
    waiting = [START]
    while (file = waiting.shift)
      next if found.include?(file) || !@tracked.key?(file)

      found << file
      waiting.concat(named(file))
    end
    found
  end

  private def named(file)
    path = File.join(@root, file)
    return [] unless File.file?(path)

    code = File.readlines(path, encoding: "UTF-8").map(&:scrub).grep_v(/\A\s*#/).join
    code.scan(PATH).map { |name| name.delete_prefix("./") } + required(file, code)
  end

  private def required(file, code)
    code.scan(/require_relative\s+["']([^"']+)["']/).map do |(name)|
      File.join(File.dirname(file), "#{name.delete_suffix('.rb')}.rb").then { |path| clean(path) }
    end
  end

  private def clean(path) = File.expand_path(path, "/").delete_prefix(File.expand_path("/"))
end
