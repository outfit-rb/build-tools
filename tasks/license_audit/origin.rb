# frozen_string_literal: true

require "open3"

class LicenseAudit
  # The repository and commit a ruby is built at, which its notices name
  # instead of any release of Outfit's, so that every release whose ruby
  # is built from the same files publishes it unchanged.
  class Origin < Data.define(:repository, :commit)
    # Where this repository is.
    OUTFIT = "https://github.com/outfit-rb/build-tools"

    # The origin of a build in the checkout at +root+: OUTFIT_COMMIT in
    # +env+, which the scripts that build in a container pass in, since
    # the build there runs as another user than the checkout's owner, and
    # git from 2.35.2 refuses such a checkout (its safe.directory); or
    # else the checkout's HEAD. Raises when neither tells.
    def self.of(env: ENV, root: ROOT)
      new(repository: OUTFIT, commit: commit(env, root))
    end

    def self.commit(env, root)
      given = env["OUTFIT_COMMIT"].to_s
      return given unless given.empty?

      out, status = Open3.capture2("git", "-C", root, "rev-parse", "HEAD", err: File::NULL)
      raise "can't tell which commit of Outfit's builds builds: git rev-parse HEAD failed in #{root}, and OUTFIT_COMMIT is not set" unless status.success?

      out.strip
    rescue SystemCallError => e
      raise "can't tell which commit of Outfit's builds builds: #{e.message}, and OUTFIT_COMMIT is not set"
    end
    private_class_method :commit
  end
end
