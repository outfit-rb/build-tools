# frozen_string_literal: true

require "rubygems"
require_relative "../../lib/outfit/license_policy"

class LicenseAudit
  # The components an audited tree may hold: those inputs/licenses.yml
  # maps for its platform, and a component for each gem specification in
  # the tree, with the files and binaries each may own.
  class Inventory
    # The inventory of what +audit+ audits: its tree, platform, and map.
    def initialize(audit)
      @audit = audit
    end

    # The components inputs/licenses.yml maps for the audit's platform
    # and the build of Ruby its pin names (LicenseAudit.entries).
    def map_components
      LicenseAudit.entries(@audit.map, @audit.platform, archive: @audit.archive, opt_in: @audit.opt_in).map do |entry|
        Component.from_map(entry, @audit.method(:expand), legal: -> (parts) { parts.select { |part| Part.describes?(part, @audit.platform, opt_in: @audit.opt_in) } })
      end
    end

    # A component for each gem specification in the tree, owning the
    # gem's files where RubyGems keeps them, in each of the ruby
    # trees that holds it (LicenseAudit#prefixes).
    def gem_components
      specifications.map { |path, spec| component(spec, gem_root, path) }.uniq(&:id)
    end

    # The license each gem's specification in the tree declares, as an
    # SPDX expression (Outfit::LicensePolicy.gem_license), by the gem's
    # name, before inputs/licenses.yml corrects any: what the tree says,
    # whatever the map says of it. Raises when two gems of one name are
    # in the tree.
    def declared_licenses
      specifications.map(&:last).uniq(&:full_name).each_with_object({}) do |spec, licenses|
        raise "#{@audit.tree} holds more than one #{spec.name} gem" if licenses.key?(spec.name)

        licenses[spec.name] = Outfit::LicensePolicy.gem_license(spec.licenses)
      end
    end

    private def gem_root
      "#{@audit.prefix}lib/ruby/gems/#{@audit.abi}"
    end

    # Each gem specification in the tree, with its path.
    private def specifications
      Dir.glob(File.join(@audit.tree, gem_root, "specifications", "{,default/}*.gemspec")).map do |path|
        [path, Gem::Specification.load(path) || raise("#{path}: not a gem specification")]
      end
    end

    # The component of the gem +spec+, whose files are under the pattern
    # +root+, and whose specification is the file +path+, in the gem
    # folder its gem_dir is in.
    private def component(spec, root, path)
      full = spec.full_name
      override = @audit.map.fetch("gems", {}).fetch(spec.name, {})
      default = path.include?("/specifications/default/")
      gems = File.dirname(path, default ? 3 : 2).delete_prefix("#{@audit.tree}/")
      Component.new(id: "gem-#{full}", name: "#{spec.name} (#{default ? 'default' : 'bundled'} gem)", version: spec.version.to_s,
        license: override.fetch("license") { Outfit::LicensePolicy.gem_license(spec.licenses) }, kind: "program",
        first_party: false, download: "https://rubygems.org/gems/#{spec.name}/versions/#{spec.version}", notice: nil, source: nil,
        ships: default ? "Ruby's default gem; its code is in lib/ruby/#{@audit.abi}" : "files under lib/ruby/gems/#{@audit.abi}/gems/#{full}",
        supplier: nil, files: gem_files(root, spec), binaries: gem_binaries(root, full), embedded: [], sha256: {},
        fallback: false, gem_dir: "#{gems}/gems/#{full}", legal: [], patches: [], build_files: [])
    end

    private def gem_files(root, spec)
      full = spec.full_name
      [
        "#{root}/gems/#{full}/**/*",
        "#{root}/specifications/#{full}.gemspec",
        "#{root}/specifications/default/#{full}.gemspec",
        "#{root}/extensions/*/*/#{full}/**/*",
        "#{root}/cache/#{full}.gem",
        "#{root}/build_info/#{full}.info",
        "#{root}/doc/#{full}/**/*",
        "#{root}/plugins/#{spec.name}_plugin.rb",
        *spec.executables.map { |executable| "{#{root}/,#{@audit.prefix}}bin/#{executable}{,.bat,.cmd}" },
      ]
    end

    private def gem_binaries(root, full)
      [
        "#{root}/gems/#{full}/**/*.{so,bundle,dll}",
        "#{root}/gems/#{full}/ext/**/*.{o,a}",
        "#{root}/extensions/*/*/#{full}/**/*.{so,bundle,dll}",
        "#{root}/extensions/*/*/#{full}/**/*.dSYM/Contents/Resources/DWARF/*",
      ]
    end
  end
end
