# frozen_string_literal: true

require_relative "error"
require_relative "archive"

module Outfit
  class RubyContents < Data.define(:gem_dir, :gems, :ruby_version, :patchlevel, :libraries, :arch, :path, :plugins, :binaries,
    :extension_api)
    def bin_dir
      [gem_dir.sub(%r{/?lib/ruby/gems/[^/]+\z}, ""), "bin"].reject(&:empty?).join("/")
    end

    SPECIFICATION = %r{\A(?<gem_dir>(?:[^/]+/)*lib/ruby/gems/[^/]+)/specifications/(?:default/)?(?<full_name>[^/]+)\.gemspec\z}
    RBCONFIG = %r{\A(?:[^/]+/)*lib/ruby/\d[^/]*/[^/]+/rbconfig\.rb\z}
    VERSION_PARTS = /^\s*CONFIG\["(MAJOR|MINOR|TEENY|PATCHLEVEL)"\] = "(-?\d+)"/
    DESCRIPTION = "RUBY_DESCRIPTION"
    ARCH = /^\s*CONFIG\["arch"\] = "([^"]+)"/
    SHARED = /^\s*CONFIG\["ENABLE_SHARED"\] = "yes"/
    PLUGIN = %r{\A(?:[^/]+/)*lib/ruby/gems/[^/]+/plugins/[^/]+_plugin\.[^/]+\z}
    LIBRARY = /\.(?:so(?:\.\d+)*|dylib|dll)\z/i

    RUBY_DLL = /\A[\w-]*-ruby\d+\.dll\z/i

    def self.read(path, under: "")
      gem_dirs = [] # : Array[String]
      gems = [] # : Array[String]
      version = nil # : String?
      arch = nil # : String?
      patchlevel = ""
      libraries = [] # : Array[String]
      plugins = [] # : Array[String]
      inside_all = [] # : Array[String]
      rbconfig = nil # : String?
      description = nil # : String?
      shared = false
      Archive.names(path).each do |name|
        inside = name.split("/", 2).last.to_s
        description = name if inside == DESCRIPTION
        next unless inside.start_with?(under)

        inside = inside.delete_prefix(under)
        libraries << inside if inside.match?(LIBRARY)
        plugins << inside if inside.match?(PLUGIN)
        inside_all << inside
        if (found = SPECIFICATION.match(inside))
          gem_dirs << found[:gem_dir].to_s
          gems << found[:full_name].to_s
        elsif RBCONFIG.match?(inside)
          rbconfig ||= name
        end
      end
      if rbconfig
        content = Archive.read(path, rbconfig)
        version = ruby_version_in(content, description && Archive.read(path, description).force_encoding(Encoding::UTF_8))
        arch = content[ARCH, 1]
        shared = content.match?(SHARED)
        patchlevel = content.scan(VERSION_PARTS).to_h["PATCHLEVEL"].to_s
      end
      raise Error, "#{path} is not one of Outfit's rubies: its rbconfig.rb names no arch" if version && arch.nil?

      contents = build(path, gem_dirs.uniq, gems, version)
      prefix = "#{contents.bin_dir}/"
      binaries = inside_all.select { |inside| inside.start_with?(prefix) && !inside.end_with?("/") }
      found = arch.to_s.include?("mingw") ? libraries.select { |library| searched?(library, contents.bin_dir) } : libraries
      contents.with(patchlevel:, libraries: found.map { |library| File.basename(library) }.uniq.sort.freeze, arch: arch.to_s,
        plugins: plugins.sort.freeze, binaries: binaries.sort.freeze, extension_api: "#{File.basename(contents.gem_dir)}#{'-static' unless shared}")
    end

    private_class_method def self.searched?(path, bin_dir)
      folder = File.dirname(path)
      folder == "#{bin_dir}/ruby_builtin_dlls" || (folder == bin_dir && File.basename(path).match?(RUBY_DLL))
    end

    def tool(name, into:)
      entry = Archive.names(path).find { |candidate| candidate.split("/", 2).last == "tools/#{name}" } or return nil
      target = File.join(into, name)
      File.binwrite(target, Archive.read(path, entry))
      File.chmod(0o755, target)
      target
    end

    private_class_method def self.ruby_version_in(rbconfig, description) # :nodoc:
      parts = rbconfig.scan(VERSION_PARTS).to_h
      version = %w[MAJOR MINOR TEENY].map { |part| parts[part] or return nil }.join(".")
      return version unless parts["PATCHLEVEL"] == "-1" && description

      #--
      # SPDX-SnippetBegin
      # SPDX-License-Identifier: Ruby OR MIT
      # SPDX-SnippetCopyrightText: Chad Fowler, Rich Kilmer, Jim Weirich and others
      # SPDX-SnippetComment: Gem.ruby_version, adapted from RubyGems'
      #   lib/rubygems.rb at Ruby v4.1.0-preview1 (2d08b5f42f), lines 965
      #   to 979, with rbconfig.rb's version and patch level in place of
      #   RUBY_VERSION and RUBY_PATCHLEVEL, for CRuby, whose engine is ruby.
      #++
      name = description[/\Aruby #{Regexp.quote(version)}([^ ]+) /, 1]
      name ? "#{version}.#{name}" : version
      #--
      # SPDX-SnippetEnd
      #++
    end

    private_class_method def self.build(path, gem_dirs, gems, version) # :nodoc:
      raise Error, "#{path} is not one of Outfit's rubies: it holds no one gem folder (#{gem_dirs.join(', ')})" unless gem_dirs.size == 1
      raise Error, "#{path} is not one of Outfit's rubies: it holds no rbconfig.rb" unless version

      new(gem_dir: gem_dirs.first.to_s, gems: gems.sort.freeze, ruby_version: version, patchlevel: "", libraries: [], arch: "", path:, plugins: [], binaries: [], extension_api: "")
    end
  end
end
