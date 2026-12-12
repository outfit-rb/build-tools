# frozen_string_literal: true

# SPDX-FileComment: Adapted from tasks/license_audit/spdx.rb on Fledge's
#   spike/permissive branch (58edf27d27912d062ccfa5c4960533a220c9eb24).
require "digest"
require "time"

class LicenseAudit
  # An SPDX 2.3 software bill of materials for a ruby, as a Hash ready
  # for JSON (https://spdx.github.io/spdx-spec/v2.3/).
  #
  # The ruby is one package, which contains a package per component
  # and every file, each with its SHA-1 (which SPDX 2.3 requires) and
  # SHA-256. Each component package CONTAINS the files it owns, and the
  # links the audit read become relationships between files and
  # packages: a file STATIC_LINKs each component compiled into it, and
  # DYNAMIC_LINKs each file in the ruby it loads.
  #
  # It names the ruby by its platform, and Outfit by the commit of the
  # +origin+ (Origin) that built it, whose address is the ruby package's
  # sourceInfo, its releases the package's downloadLocation, and its
  # repository the document's namespace, never by a release of Outfit's,
  # as Notices does, so that every release whose ruby is built from the
  # same files publishes it unchanged.
  class Spdx
    # The SPDXID of the ruby's own package (#ruby_package).
    RUBY_ID = "SPDXRef-Outfit-ruby"

    # +texts+ (Texts) gives the full text of each license SPDX's list
    # doesn't name, a LicenseRef.
    def initialize(report, origin:, texts: Texts.new(YAML.safe_load_file(MAP), legal: ""),
      created: Time.at(Integer(ENV.fetch("SOURCE_DATE_EPOCH", Time.now.to_i.to_s))).utc
    )
      @report = report
      @texts = texts
      @origin = origin
      @commit = origin.commit
      @created = created
    end

    def to_h
      name = ReleaseName.folder(@report.platform, opt_in: @report.opt_in)
      present = @report.present
      {
        "spdxVersion" => "SPDX-2.3",
        "dataLicense" => "CC0-1.0",
        "SPDXID" => "SPDXRef-DOCUMENT",
        "name" => name,
        "documentNamespace" => "#{@origin.repository}/spdx/#{name}-#{@commit}-#{digest}",
        "creationInfo" => { "created" => @created.iso8601, "creators" => ["Tool: outfit-license-audit-#{@commit}"] },
        "packages" => [ruby_package(name, present), *present.map { |component| package(component) }],
        "files" => @report.owners.keys.sort.map { |path| file(path) },
        "hasExtractedLicensingInfos" => extracted(present),
        "relationships" => relationships(present),
      }
    end

    # The ruby's package, which DESCRIBES the document and CONTAINS each
    # component's, under an SPDXID no component's package can have: each
    # of those starts SPDXRef-Package- (#package_id), and Ruby is one. Its
    # license is every component's, since it holds them all.
    private def ruby_package(name, present)
      license = Outfit::LicensePolicy.all_of(present.map { |component| @report.license_declared(component) })
      {
        "SPDXID" => RUBY_ID,
        "name" => name,
        "versionInfo" => @commit,
        "sourceInfo" => "built at #{@origin.url}",
        "supplier" => "Organization: setdef",
        "downloadLocation" => @origin.releases,
        "filesAnalyzed" => false,
        "licenseConcluded" => license,
        "licenseDeclared" => license,
        "copyrightText" => "NOASSERTION",
        "primaryPackagePurpose" => "APPLICATION",
      }
    end

    # A component that owns files lists them (filesAnalyzed), with the
    # verification code SPDX 2.3 section 7.9 defines over their SHA-1s; one
    # that is only compiled into others' files has none of its own.
    private def package(component)
      owned = @report.owned(component)
      package = {
        "SPDXID" => package_id(component),
        "name" => component.name,
        "versionInfo" => component.version,
        "supplier" => component.supplier || "NOASSERTION",
        "downloadLocation" => component.download,
        "filesAnalyzed" => !owned.empty?,
        "licenseConcluded" => @report.license_declared(component),
        "licenseDeclared" => @report.license_declared(component),
        "copyrightText" => "NOASSERTION",
        "comment" => "Ships as: #{component.ships}",
      }
      return package if owned.empty?

      package.merge("licenseInfoFromFiles" => owned.flat_map { |path| Outfit::LicensePolicy.licenses(@report.license_of(path)) }.uniq.sort,
        "packageVerificationCode" => { "packageVerificationCodeValue" => Digest::SHA1.hexdigest(owned.map { |path| sha1(path) }.sort.join) })
    end

    private def file(path)
      {
        "SPDXID" => file_id(path),
        "fileName" => "./#{path}",
        "checksums" => [
          { "algorithm" => "SHA1", "checksumValue" => sha1(path) },
          { "algorithm" => "SHA256", "checksumValue" => Digest::SHA256.hexdigest(bytes(path)) },
        ],
        "licenseConcluded" => @report.license_of(path),
        "copyrightText" => "NOASSERTION",
      }
    end

    private def extracted(present)
      present.flat_map { |component| Outfit::LicensePolicy.ids(@report.license_declared(component)) }.uniq.sort.grep(/\ALicenseRef-/).map do |id|
        { "licenseId" => id, "name" => id.delete_prefix("LicenseRef-"), "extractedText" => @texts.text(id).to_s }
      end
    end

    private def relationships(present)
      describes = [{ "spdxElementId" => "SPDXRef-DOCUMENT", "relationshipType" => "DESCRIBES", "relatedSpdxElement" => RUBY_ID }]
      contains = present.map { |component| relationship(RUBY_ID, "CONTAINS", package_id(component)) }
      owns = @report.owners.sort.map { |path, owner| relationship(package_id(owner), "CONTAINS", file_id(path)) }
      static = @report.embeds.sort.flat_map do |path, ids|
        ids.uniq.filter_map do |id|
          component = present.find { |candidate| candidate.id == id }
          relationship(file_id(path), "STATIC_LINK", package_id(component)) if component && @report.owners.key?(path)
        end
      end
      dynamic = @report.links.sort.flat_map do |path, libraries|
        libraries.values.grep(String).uniq.map { |library| relationship(file_id(path), "DYNAMIC_LINK", file_id(library)) }
      end
      describes + contains + owns + static + dynamic
    end

    private def relationship(from, type, to)
      { "spdxElementId" => from, "relationshipType" => type, "relatedSpdxElement" => to }
    end

    private def bytes(path)
      @report.symlink?(path) ? File.readlink(File.join(@report.tree, path)) : @report.bytes(path)
    end

    private def sha1(path)
      (@sha1 ||= {})[path] ||= Digest::SHA1.hexdigest(bytes(path))
    end

    private def package_id(component)
      "SPDXRef-Package-#{component.id.gsub(/[^A-Za-z0-9.-]/, '-')}"
    end

    private def file_id(path)
      "SPDXRef-File-#{Digest::SHA256.hexdigest(path)[0, 16]}"
    end

    private def digest
      Digest::SHA256.hexdigest(@report.owners.keys.sort.join("\n"))[0, 16]
    end
  end
end
