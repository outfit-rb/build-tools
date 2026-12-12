# frozen_string_literal: true

class LicenseAudit
  # What the audit found: the components present, which file each
  # component owns, what each compiled file links and has compiled in,
  # every violation, and the bytes of each file the audit read from
  # inside an archive (LicenseAudit#bytes), by its ARCHIVE!ENTRY name;
  # +opt_in+ says whether the tree is its platform's opt-in ruby.
  class Report < Data.define(:platform, :opt_in, :tree, :components, :owners, :binaries, :links, :embeds, :violations, :archived)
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

    # The SPDX expression the file at +path+ is distributed under: its
    # owner's license and the license of each component compiled into it.
    def license_of(path)
      ids = embeds.fetch(path, [])
      Outfit::LicensePolicy.all_of([owners.fetch(path), *components.select { |component| ids.include?(component.id) }].map(&:license))
    end
  end
end
