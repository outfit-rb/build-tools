# frozen_string_literal: true

require "open3"

class LicenseAudit
  # The repository and commit a ruby is built at, whose files hold the
  # pins of what it is built from. Its notices hold them instead of any
  # release of Outfit's, so that every release whose ruby is built from
  # the same files publishes it unchanged. A caller's run of rubies.yml
  # builds from the pins of the caller's commit, which also pins the
  # commit of this repository whose code builds, so the run names the
  # caller's.
  class Origin < Data.define(:repository, :commit)
    # Where this repository is.
    OUTFIT = "https://github.com/outfit-rb/build-tools"

    # The origin of a build in the checkout at +root+: the repository
    # OUTFIT_REPOSITORY in +env+ names, as a URL, with the commit
    # OUTFIT_COMMIT names, as rubies.yml gives a caller's; or else this
    # repository, at OUTFIT_COMMIT, which the scripts that build in a
    # container pass in, since the build there runs as another user than
    # the checkout's owner, and git from 2.35.2 refuses such a checkout
    # (its safe.directory), or at the checkout's HEAD. Raises when
    # OUTFIT_REPOSITORY comes without OUTFIT_COMMIT, whose pair would be
    # a commit of another repository, and when nothing tells the commit.
    # The commit comes from +git+, the command that runs Git.
    def self.of(env: ENV, root: ROOT, git: "git")
      repository = env["OUTFIT_REPOSITORY"].to_s
      return new(repository: OUTFIT, commit: commit(env, root, git)) if repository.empty?
      raise "OUTFIT_REPOSITORY is set without OUTFIT_COMMIT, the commit of #{repository} to name" if env["OUTFIT_COMMIT"].to_s.empty?

      new(repository:, commit: env.fetch("OUTFIT_COMMIT"))
    end

    # The address of the repository's files at the commit.
    def url
      "#{repository}/tree/#{commit}"
    end

    # The address of the repository's releases, any of which may publish
    # the ruby.
    def releases
      "#{repository}/releases"
    end

    def self.commit(env, root, git)
      given = env["OUTFIT_COMMIT"].to_s
      return given unless given.empty?

      out, status = Open3.capture2(git, "-C", root, "rev-parse", "HEAD", err: File::NULL)
      raise "can't tell which commit of Outfit's builds builds: git rev-parse HEAD failed in #{root}, and OUTFIT_COMMIT is not set" unless status.success?

      out.strip
    rescue SystemCallError => e
      raise "can't tell which commit of Outfit's builds builds: #{e.message}, and OUTFIT_COMMIT is not set"
    end
    private_class_method :commit
  end
end
