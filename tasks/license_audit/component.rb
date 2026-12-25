# frozen_string_literal: true

class LicenseAudit
  # Something the tree ships: a component from the map, or a gem. Its
  # +patches+ are those of Outfit's patches, by their paths in the
  # patches folder, and its +build_files+ are those of this repository's
  # code that builds a ruby, by their paths from its root, that hold its
  # code as snippets (LicenseAudit::Snippet); a gem has none.
  class Component < Data.define(:id, :name, :version, :license, :kind, :first_party, :download, :notice, :source, :ships,
    :supplier, :files, :binaries, :embedded, :sha256, :fallback, :gem_dir, :legal, :patches, :build_files)
    # +legal+ chooses which of the entry's legal parts (LicenseAudit::Part)
    # describe the audited ruby, as LicenseAudit.entries chooses entries.
    def self.from_map(entry, expand, legal: -> (_parts) { [] })
      new(id: entry.fetch("id"), name: entry.fetch("name"), version: expand.call(entry.fetch("version").to_s),
        license: entry.fetch("license"), kind: entry.fetch("kind"), first_party: entry.fetch("first_party", false),
        download: entry.fetch("download"), notice: entry["notice"], source: entry["source"], ships: expand.call(entry.fetch("ships")),
        supplier: entry["supplier"], files: Array(entry["files"]), binaries: Array(entry["binaries"]),
        embedded: Array(entry["embedded"]), sha256: entry.fetch("sha256", {}), fallback: entry.fetch("fallback", false), gem_dir: nil,
        legal: legal.call(entry.fetch("legal", [])).map { |part| Part.from_map(part) }, patches: Array(entry["patches"]),
        build_files: Array(entry["build_files"]))
    end

    # Whether the entry lists +path+ among its patches or build files.
    def lists?(path)
      [*patches, *build_files].include?(path)
    end
  end
end
