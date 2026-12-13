# frozen_string_literal: true

require "open3"
require "tmpdir"

# A git repository in a temporary folder, whose files a test writes and
# stages, for a task that reads the files git tracks.
class Checkout
  attr_reader :root

  def initialize
    @root = Dir.mktmpdir("checkout")
    git("init", "-q", "--initial-branch=trunk")
  end

  # Writes the files, each path with its content, and stages them.
  def track(files)
    write(files)
    git("add", "--", *files.keys)
  end

  # Writes the files and leaves them untracked.
  def write(files)
    files.each do |path, content|
      FileUtils.mkdir_p(File.dirname(File.join(@root, path)))
      File.write(File.join(@root, path), content)
    end
  end

  def read(path) = File.read(File.join(@root, path))

  # Commits what is staged, as the commit +message+, and answers its id.
  def commit(message)
    git("commit", "-q", "-m", message)
    git("rev-parse", "HEAD").strip
  end

  def remove
    FileUtils.rm_rf(@root)
  end

  def git(*)
    out, err, status = Open3.capture3("git", "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", *, chdir: @root)
    raise "git #{[*].join(' ')}: #{err}" unless status.success?

    out
  end
end
