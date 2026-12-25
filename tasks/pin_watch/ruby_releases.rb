# frozen_string_literal: true

class PinWatch
  # Ruby's releases, from the list that Ruby's maintainers make its
  # website from (ruby-releases in inputs/upstreams.yml): an array of
  # entries in YAML, each with a release's version, its date, and the URL
  # and SHA-256 of each of its archives, by the archive's kind.
  #
  # The maintainers can list a release before they publish its tarball, so
  # a release is out only once its tarball can be downloaded.
  class RubyReleases < Data.define(:url)
    # A version the pin can hold. The list's patch levels, such as
    # 2.0.0-p648, end with Ruby 2.0.
    VERSION = /\A\d+\.\d+\.\d+(?:-(?:preview|rc)\d+)?\z/

    # The archive a ruby is built from, a .tar.gz, by its key in an entry.
    ARCHIVE = "gz"

    # Every version the list +body+ holds.
    def versions(body) = releases(body).keys

    # The day each version of the list +body+ came out, as an ISO 8601
    # date.
    def dates(body)
      releases(body).transform_values { |release| release["date"] }.compact.transform_values(&:to_s)
    end

    # The SHA-256 the list +body+ gives the tarball of +version+, or nil:
    # it gives none for a release before 2.4.2.
    def sha256(body, version) = releases(body).dig(version, "sha256", ARCHIVE)

    # The versions of +versions+ that are on their way, each with why:
    # the list +body+ holds them, and their tarballs can't be downloaded,
    # as the block answers for each tarball's URL.
    def withheld(versions, body)
      tarballs = releases(body).slice(*versions).transform_values { |release| release.dig("url", ARCHIVE) }
      tarballs.reject { |_, tarball| tarball && yield(tarball) }
        .transform_values { "it is on its way: Ruby lists it, and its tarball can't be downloaded yet" }
    end

    # The entry of each version the list +body+ holds.
    private def releases(body)
      list = YAML.safe_load(body, permitted_classes: [Date])
      raise Error, "#{url} is no list of Ruby's releases" unless list.is_a?(Array)

      list.to_h { |release| [release["version"].to_s, release] }.select { |version, _| VERSION.match?(version) }
    rescue Psych::Exception => e
      raise Error, "#{url} is no list of Ruby's releases: #{e.message}"
    end
  end
end
