# frozen_string_literal: true

class LicenseAudit
  # Judges each component a tree ships by Outfit's license policy
  # (Outfit::LicensePolicy), which docs/contributors/licensing.md rules:
  # in a default ruby, only a license ruled for both rubies; in an
  # opt-in ruby, one ruled opt-in only too, as follows. A notice-only or
  # attribution license anywhere, a
  # file-level one only for unmodified files, and an LGPL one either as
  # its own shared library with a source pin, or linked into another
  # component that is not Outfit's own and whose source Outfit publishes
  # beside the LGPL library's, or whose object code the ruby carries
  # there (SourceBundle.relink_folder), so whoever receives an app can
  # rebuild or link that component again with
  # another copy of the library (LGPL-2.1, section 6(a)). An LGPL library
  # is never allowed linked into the program an app's developer ships as
  # their own, the launcher. A license that asks whoever distributes a
  # binary for its source (GPL-2.0-or-later, section 3) is allowed when
  # Outfit publishes the component's source. That source itself, which
  # the ruby carries in notices/sources/, is allowed under its own
  # license, since carrying source asks nothing of the app. Code of a
  # part under a license that asks the ruby to carry its source
  # (Artistic-1.0-Perl) is allowed in either ruby when the ruby carries
  # each file of Ruby's source it comes from, as Ruby's source holds it
  # (SourceBundle::RUBY).
  class Policy
    # A policy that reads source pins from +sources+ (inputs/sources.yml)
    # and reports each violation to +violate+, with its rule, path, and
    # message. +source+ is the RubySource::Tarball of the Ruby source the
    # ruby is built from, which the files it carries must match; without
    # it, they need only be there. +patched+ gives each path of Ruby's
    # source that the patches the ruby's build applied change, with the
    # patch that changes it.
    def initialize(sources, violate, source: nil, patched: {})
      @sources = sources
      @violate = violate
      @source = source
      @patched = patched
    end

    # Reports each way +component+, which +report+ found in the tree,
    # breaks the policy.
    def check(component, report)
      report.legal(component).each { |part| check_part(component, part, report) }
      where = (report.owned(component) + report.embedded_in(component)).first.to_s
      return check_source(component, report, where) if component.kind == "source"

      category = LicenseAudit.category(component.license)
      if !report.opt_in && Policy.opt_in_only?(category)
        return @violate.call("policy", where, "#{component.id} is #{component.license}, which the policy allows only in the opt-in ruby")
      end

      case category
      when :notice_only, :attribution then nil
      when :file_level
        return if component.kind == "files"

        @violate.call("policy", where, "#{component.id} is #{component.license}, allowed only for unmodified files, but ships as #{component.kind}")
      when :source_in_ruby
        return if published?(component) || report.legal(component).any? { |part| LicenseAudit.category(part.license) == :source_in_ruby }

        @violate.call("policy", where, "#{component.id} is #{component.license}, which asks the ruby to carry its source, and needs a source pin in inputs/sources.yml")
      when :source_offer
        return if published?(component)

        @violate.call("policy", where, "#{component.id} is #{component.license}, which asks for its source, and needs a source pin in inputs/sources.yml")
      when :shared_library
        check_shared_library(component, report, where)
      else
        @violate.call("policy", where, "#{component.id} is #{component.license}, which the policy does not allow in an app")
      end
    end

    # A part of +component+ (LicenseAudit::Part), such as code Ruby's
    # LEGAL lists, ships inside its component's files, so only a license
    # that asks for no more than notices, or the source of the part's own
    # files carried in the ruby (SourceBundle::RUBY), or in an opt-in ruby
    # a credit, may cover it: one that asks for a form to ship in, or for
    # the source of whatever holds it, would ask it of the component's
    # files too.
    private def check_part(component, part, report)
      refusal = Policy.refusal(part.license, opt_in: report.opt_in)
      return @violate.call("policy", report.reached(part).first.to_s, "#{component.id} holds #{part.name} under #{part.license}, which the policy #{refusal}") if refusal

      check_carried(component, part, report) if LicenseAudit.category(part.license) == :source_in_ruby
    end

    # A part under a license that asks the ruby to carry its source
    # (licensing.md, Artistic-1.0-Perl) needs each file of Ruby's source
    # under its paths in SourceBundle::RUBY, byte for byte as Ruby's
    # source holds it, and no patch the build applied may change one,
    # which licensing.md forbids: the ruby would then carry the source of
    # something other than what it holds.
    private def check_carried(component, part, report)
      @patched.select { |path, _patch| part.covers?(path) }.each do |path, patch|
        @violate.call("policy", patch, "changes #{path}, which #{component.id} holds under #{part.license}, and licensing.md forbids Outfit's patches to change it")
      end
      held = "#{component.id} holds #{part.name} under #{part.license}, which asks the ruby to carry"
      uncarried(part, report).each do |name, bytes|
        message = if @source.nil? then "#{held} its source here, and the ruby holds none"
        elsif bytes then "#{held} this file as Ruby's source holds it, and the ruby doesn't"
        else "#{held} its source, and Ruby's source holds no file at #{name}"
        end
        @violate.call("policy", "#{SourceBundle::RUBY}/#{name}", message)
      end
    end

    # Each file of Ruby's source under +part+'s paths that the ruby doesn't
    # carry in SourceBundle::RUBY as Ruby's source holds it, by its path
    # there, with its bytes in Ruby's source, or nil where Ruby's source
    # holds no file at that path. Without Ruby's source, each of the
    # part's paths that the ruby carries no file at or under.
    private def uncarried(part, report)
      folder = "#{SourceBundle::RUBY}/"
      carried = report.owners.keys.filter_map { |path| path.delete_prefix(folder) if path.start_with?(folder) }
      return part.paths.reject { |path| carried.any? { |name| part.with(paths: [path]).covers?(name) } }.to_h { |path| [path, nil] } unless @source

      names = part.paths.flat_map { |path| @source.listed(path).then { |listed| listed.empty? ? [path] : listed } }
      held = RubySource.read(@source.path, names)
      names.to_h { |name| [name, held[name]] }.reject { |name, bytes| bytes && carried.include?(name) && report.bytes("#{folder}#{name}") == bytes }
    end

    # Why the policy refuses a part (LicenseAudit::Part) under +license+
    # in a ruby, the platform's opt-in ruby with +opt_in+, as the words
    # after "the policy", or nil when it allows it: a part may be under a
    # license that asks for notices at most, or for its own source in the
    # ruby, and in an opt-in ruby for a credit.
    def self.refusal(license, opt_in:)
      category = LicenseAudit.category(license)
      return nil if %i[notice_only source_in_ruby].include?(category) || (opt_in && category == :attribution)

      (opt_in || !opt_in_only?(category)) ? "does not allow in an app" : "allows only in the opt-in ruby"
    end

    # Whether a license of +category+ may be in an opt-in ruby and not in a
    # default ruby.
    def self.opt_in_only?(category)
      Outfit::LicensePolicy::OPT_IN.include?(category) && !Outfit::LicensePolicy::DEFAULT.include?(category)
    end

    private def check_shared_library(component, report, where)
      return check_linked(component, report, where) if component.kind != "shared_library" && !report.embedded_in(component).empty?
      unless component.kind == "shared_library"
        return @violate.call("policy", where, "#{component.id} is #{component.license}, allowed only as a separate shared library, but ships as #{component.kind}")
      end

      @violate.call("policy", where, "#{component.id} is #{component.license} and needs a source pin in inputs/sources.yml") unless @sources.key?(component.source.to_s)
      report.owned(component).each do |path|
        next if report.symlink?(path) && link_to_own_file?(component, path, report)

        format = report.binaries[path]&.format
        @violate.call("policy", path, "#{component.id} is #{component.license}, so this file must be a shared library, not #{format.inspect}") unless %i[elf pe macho].include?(format)
      end
      return if report.embedded_in(component).all? { |path| report.owners[path].equal?(component) }

      @violate.call("policy", where, "#{component.id} is #{component.license} and is compiled into a file it does not own")
    end

    # Whether the symbolic link +path+ points at a file +component+ owns.
    # A link holds no code, so a library may own one, such as the
    # libcrypt.so that an opt-in glibc Linux ruby has beside libcrypt.so.2,
    # for a gem's -lcrypt; a link to another component's file is not the
    # library's.
    private def link_to_own_file?(component, path, report)
      link = File.join(report.tree, path)
      target = File.expand_path(File.readlink(link), File.dirname(link))
      report.owners[target.delete_prefix("#{report.tree}/")].equal?(component)
    end

    # An LGPL library linked into other files: each must be owned by a
    # component which is not Outfit's, and whose own source Outfit
    # publishes or whose object code the ruby carries beside the
    # library's source (#relinkable?), and the library's source must be
    # published too.
    private def check_linked(component, report, where)
      @violate.call("policy", where, "#{component.id} is #{component.license} and needs a source pin in inputs/sources.yml") unless published?(component)
      report.embedded_in(component).each do |path|
        owner = report.owners[path]
        next if owner && !owner.first_party && (published?(owner) || relinkable?(component, path, report))

        @violate.call("policy", path, "#{component.id} is #{component.license}, linked into a file whose own source Outfit does not publish")
      end
    end

    # Whether the ruby carries the rest of the object code of +path+, a
    # file +component+ is linked into, in the folder beside that
    # component's source (SourceBundle.relink_folder), owned by the
    # file's own component, from which whoever receives the ruby can link
    # the file again with a modified copy of the library.
    private def relinkable?(component, path, report)
      folder = "#{SourceBundle.relink_folder(component.source.to_s, path)}/"
      report.owners.any? { |file, owner| file.start_with?(folder) && owner.equal?(report.owners[path]) }
    end

    # A component's source, carried so that the app passes it on with the
    # component's object code (LGPL-2.1, section 6(a)): its license is the
    # component's, which asks nothing of the app for carrying it, but it
    # must be the source of a pin Outfit publishes, and lie in the
    # ruby's notices/sources/, where no program loads it.
    private def check_source(component, report, where)
      @violate.call("policy", where, "#{component.id} is the source of nothing inputs/sources.yml pins") unless published?(component)
      report.owned(component).each do |path|
        next if path.start_with?("#{SourceBundle::FOLDER}/") && !report.binaries.key?(path)

        @violate.call("policy", path, "#{component.id} is source, so this file must be a file of #{SourceBundle::FOLDER}/ that is not compiled code")
      end
    end

    # Whether Outfit publishes +component+'s source beside the ruby.
    def published?(component)
      @sources.key?(component.source.to_s)
    end
  end
end
