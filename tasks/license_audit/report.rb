# frozen_string_literal: true

class LicenseAudit
  # What the audit found: the components present, which file each
  # component owns, what each compiled file links and has compiled in,
  # every violation, and the bytes of each file the audit read from
  # inside an archive (LicenseAudit#bytes), by its ARCHIVE!ENTRY name;
  # +opt_in+ says whether the tree is its platform's opt-in ruby, and
  # +snippets+ are the snippets of other projects' code in the patches
  # its build applied and the code that builds it (LicenseAudit::Snippet);
  # +unmapped+ are the paths Ruby's LEGAL lists that inputs/licenses.yml
  # doesn't name, under terms the audit recognized
  # (LegalMap::Recognized), and those it names that LEGAL and Ruby's
  # source no longer hold (LegalMap::Dropped), for a person to map;
  # +credits+ is what the source files of each component say of copyright
  # and terms (Credits), by its id.
  class Report < Data.define(:platform, :opt_in, :tree, :components, :owners, :binaries, :links, :embeds, :violations, :archived, :wholes, :within,
    :snippets, :unmapped, :credits)
    # The bytes of the file at +path+ in the tree, or of the archive
    # entry it names.
    def bytes(path)
      archived.fetch(path) { File.binread(File.join(tree, path)) }
    end

    def symlink?(path)
      !archived.key?(path) && File.symlink?(File.join(tree, path))
    end

    def owned(component)
      owners.select { |_path, owner| owner.equal?(component) }.keys.sort
    end

    def embedded_in(component)
      embeds.select { |_path, ids| ids.include?(component.id) }.keys.sort
    end

    def present
      components.select { |component| !owned(component).empty? || !embedded_in(component).empty? }
    end

    # The component present that holds the code of +snippet+: one that
    # lists its file among its patches or build files, under a license that
    # names every license the snippet gives. Nil when none does, as when no
    # entry lists the file, or the entry's files hold none of its code.
    def holder(snippet)
      ids = snippet.license && Outfit::LicensePolicy.ids(snippet.license)
      ids && present.find { |component| component.lists?(snippet.path) && (ids - Outfit::LicensePolicy.ids(component.license)).empty? }
    end

    # The SPDX expression the file at +path+ is distributed under: the
    # license of the part of its owner it is wholly the code of, or else
    # its owner's, with the license of each part and component compiled
    # into it.
    def license_of(path)
      ids = embeds.fetch(path, [])
      own = wholes.fetch(path) { owners.fetch(path) }
      Outfit::LicensePolicy.all_of([own, *within.fetch(path, []), *components.select { |component| ids.include?(component.id) }].map(&:license))
    end

    # The parts of +component+ (LicenseAudit::Part) that reach a file of
    # the tree.
    def legal(component)
      component.legal.select { |part| (wholes.values + within.values.flatten).any? { |found| found.equal?(part) } }
    end

    # The files +part+ reaches, wholly or compiled in.
    def reached(part)
      (wholes.select { |_path, found| found.equal?(part) }.keys + within.select { |_path, found| found.any? { |each| each.equal?(part) } }.keys).uniq.sort
    end

    # The SPDX expression +component+ is distributed under: its own
    # license and that of each of its parts the tree holds.
    def license_declared(component)
      Outfit::LicensePolicy.all_of([component.license, *legal(component).map(&:license)])
    end
  end
end
