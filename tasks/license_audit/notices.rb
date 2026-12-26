# frozen_string_literal: true

# SPDX-FileComment: Adapted from tasks/license_audit/notices.rb on Fledge's
#   spike/permissive branch (58edf27d27912d062ccfa5c4960533a220c9eb24).
class LicenseAudit
  # The NOTICES.txt a ruby ships in notices/, written from the audit's
  # Report: every component, its license, how it ships and where its
  # source is; for each LGPL library, what its recipient may do and where
  # its exact source is, first in the ruby's own notices/sources/ and then
  # in the releases; then the full text of every license, so the file
  # stands alone when it is copied out of the ruby, as the release copies
  # it.
  #
  # It names no release, so that every release whose ruby is built from
  # the same files publishes it unchanged: the address of a release's
  # source bundle has TAG in it, which the header says how to read.
  #
  # A license text comes from the component's folder in +notices+
  # (copied in below), from the license files a bundled gem ships in its
  # own folder, or, for a default gem, from Ruby's own COPYING and LEGAL.
  # #missing lists the components whose text none of these holds, which
  # RubyBuilder refuses to ship.
  #
  # +legal+ is the text of Ruby's LEGAL in the source the ruby is built
  # from, which lists the code of others in Ruby, and the default gems
  # among it. It goes with Ruby's folder of license texts (RUBY), in place
  # of any LEGAL that folder holds: a copy kept apart from the source,
  # such as a caller's, may be another Ruby's.
  class Notices
    NOTICES = File.join(ROOT, "inputs", "notices")
    LICENSE_FILE = /\A(?:LICEN[CS]E|COPYING|BSDL|MIT-LICENSE|PSFL|LEGAL|license_of_)/i
    RUBY_LICENSES = ["Ruby", "Ruby OR BSD-2-Clause", "BSD-2-Clause OR Ruby"].freeze

    # The folder of Ruby's license texts in +notices+, which Ruby's LEGAL
    # goes with.
    RUBY = "ruby"

    def initialize(report, origin:, map:, version:, legal:, notices: NOTICES)
      @version = version
      @report = report
      @origin = origin
      @map = map
      @legal = legal
      @notices = notices
      @texts = Texts.new(map, legal:, notices:)
    end

    # The licenses and exceptions the ruby holds, whose text inputs/licenses.yml's
    # texts doesn't give.
    def missing_texts
      held.reject { |id| @texts.path(id) }
    end

    # Each license and exception identifier the ruby's components and
    # their parts are under.
    private def held
      @report.present.flat_map { |component| Outfit::LicensePolicy.ids(@report.license_declared(component)) }.uniq.sort
    end

    # Each copyright line of a snippet in the patches the ruby's build
    # applied (Report#snippets) that the folders of notices of the
    # component holding its code (Report#holder) don't carry, with the
    # snippet: a license such as BSD-2-Clause asks for that very notice.
    def missing_copyrights
      @report.snippets.filter_map { |snippet| (holder = @report.holder(snippet)) && [snippet, holder] }.flat_map do |snippet, holder|
        texts = Array(holder.notice).flat_map { |folder| notice_texts(folder).values }
        snippet.copyrights.reject { |copyright| texts.any? { |text| text.include?(copyright) } }.map { |copyright| [snippet, copyright] }
      end
    end

    # The ids of the components present whose license text is nowhere.
    def missing
      @report.present.reject { |component| license_text(component) }.map(&:id)
    end

    def text
      present = @report.present.sort_by { |component| [component.first_party ? 0 : 1, component.gem_dir ? 1 : 0, component.name.downcase] }
      [
        header(present),
        "COMPONENTS",
        "",
        *present.map { |component| entry(component) },
        *lgpl(present),
        *published(present),
        *copyrights(present),
        "LICENSE TEXTS",
        "",
        *texts(present),
      ].join("\n")
    end

    # The lines that state a copyright in the source files of each component
    # (LicenseAudit::Code), under the license those files give, whose text
    # LICENSE TEXTS has as they word it.
    private def copyrights(present)
      credited = present.to_h { |component| [component.name, @report.credits[component.id]&.copyrights || {}] }.reject { |_name, copyrights| copyrights.empty? }
      return [] if credited.empty?

      intro = <<~COPYRIGHTS
        COPYRIGHT LINES IN THE SOURCE

        The source files of the components below have these copyright lines,
        each under the license it is listed with. Some of those files are
        compiled only for another processor or system, or only when a build
        asks for them, and aren't in this ruby.

      COPYRIGHTS
      [intro, *credited.map { |name, copyrights| credit(name, copyrights) }]
    end

    private def credit(name, copyrights)
      [name, *copyrights.sort.flat_map { |license, lines| ["  #{license}", *lines.map { |line| "    #{line}" }] }, ""].join("\n")
    end

    private def header(present)
      intro = <<~HEADER
        The ruby in this folder

        This folder holds a ruby that Outfit (#{Origin::OUTFIT})
        built from Ruby's source, at this commit, which holds the pins of
        what the ruby is built from:

          #{@origin.url}

        Ruby, and the libraries compiled into it or shipped beside it, are
        the work of the people below, under the licenses named. The full
        text of each license is at the end of this file. notices/sbom.spdx.json,
        an SPDX 2.3 software bill of materials, lists every file of the ruby
        with its checksums, and what each compiled file links.

        The gems installed into this ruby later, and any program that carries
        it, are not listed here: their licenses are for whoever installs or
        builds them.

      HEADER
      return intro unless present.any? { |component| component.source && component.kind != "source" }

      intro + <<~VERSION
        Where an address below says TAG, read it as the tag of an Outfit
        release that publishes this ruby.

      VERSION
    end

    private def entry(component)
      text_at = license_text(component)
      <<~ENTRY
        #{component.name}
          Version: #{component.version}
          License: #{@report.license_declared(component)}
          Ships as: #{component.ships}
          Source: #{component.download}
          License text: #{text_at || 'MISSING'}
      ENTRY
    end

    private def license_text(component)
      return "#{Array(component.notice).join('/, ')}/, below" if component.notice
      return gem_text(component) if component.gem_dir

      paths = Outfit::LicensePolicy.ids(component.license).map { |id| @texts.path(id) }
      "#{paths.join(', ')}, below" if paths.all?
    end

    private def gem_text(component)
      files = gem_license_files(component)
      return files.join(", ") unless files.empty?

      name = component.name[/\A\S+/].to_s
      override = @map.fetch("gems", {}).fetch(name, {})
      return "#{override['notice']}/, below" if override["notice"]
      return "#{component.gem_dir}/#{override['text']}" if override["text"]
      return "Ruby's COPYING, in ruby/, below" if RUBY_LICENSES.include?(component.license)
      return "Ruby's LEGAL, in ruby/, below" if @legal.match?(%r{^\[(?:lib|ext)/#{Regexp.escape(name)}(?:\.rb)?\]})

      nil
    end

    private def gem_license_files(component)
      directory = File.join(@report.tree, component.gem_dir)
      return [] unless File.directory?(directory)

      Dir.children(directory).grep(LICENSE_FILE).sort.map { |file| "#{component.gem_dir}/#{file}" }
    end

    private def lgpl(present)
      libraries = present.select { |component| component.kind == "shared_library" && component.license.include?("LGPL") }
      linked = present.select { |component| relinked?(component) }
      return [] if libraries.empty? && linked.empty?

      bundle = release_bundle
      [
        "LIBRARIES UNDER THE GNU LESSER GENERAL PUBLIC LICENSE",
        "",
        *libraries.map { |library| lgpl_entry(library, bundle) },
        *linked.map { |library| linked_entry(library, bundle) },
      ]
    end

    # Whether +component+ is LGPL code linked into other files of the
    # ruby, whose object code the ruby carries for relinking
    # (SourceBundle.relink_folder).
    private def relinked?(component)
      !%w[shared_library source].include?(component.kind) && component.license.include?("LGPL") && !relinkable(component).empty?
    end

    # The files of the ruby that hold the object code from which the
    # files +component+ is linked into are linked again.
    private def relinkable(component)
      folder = "#{File.join(SourceBundle::FOLDER, component.source.to_s, 'relink')}/"
      @report.owners.keys.select { |path| path.start_with?(folder) }
    end

    private def linked_entry(library, bundle)
      files = @report.embedded_in(library).map { |path| "  #{path}" }.join("\n")
      <<~LGPL
        #{library.name}, version #{library.version}, is licensed under
        #{library.license}.
        It is not part of Ruby's own code: it was linked into these files
        when they were built:

        #{files}

        The rest of each file's object code is in this ruby, in

          #{File.join(SourceBundle::FOLDER, library.source.to_s, 'relink')}/

        so that you may link each file again with another build of that code,
        including one you modified. #{where_source(library, bundle)}
        and its authors publish it at #{library.download}.

      LGPL
    end

    # Where each release that publishes the ruby keeps its source bundle,
    # with TAG for the release's tag, which the header says how to read.
    private def release_bundle
      "#{@origin.releases}/download/TAG/#{ReleaseName.assets(@version, @report.platform, opt_in: @report.opt_in).fetch(:sources)}"
    end

    private def lgpl_entry(library, bundle)
      files = @report.owned(library).map { |path| "  #{path}" }.join("\n")
      <<~LGPL
        #{library.name}, version #{library.version}, is licensed under
        #{library.license}.
        It is not part of Ruby's own code: it ships as its own shared
        library, which Ruby loads when it starts:

        #{files}

        You may replace that file with another build of the library, including
        one you modified, as long as it keeps the same interface, and Ruby
        will use it. #{where_source(library, bundle)}
        and its authors publish it at #{library.download}.

      LGPL
    end

    # Where +component+'s complete source is, and how this copy was built
    # from it: in the ruby's own notices/sources/, when it carries it
    # there (SourceBundle), and in each release's +bundle+.
    private def where_source(component, bundle)
      folder = in_ruby(component)
      return "Its complete source code, and how this copy was built from it,\nare in each Outfit release that publishes this ruby, at\n\n  #{bundle}\n" unless folder

      <<~WHERE
        Its complete source code, and how this copy was built from it,
        are in this ruby, in

          #{folder}

        which whoever passes this ruby on passes on with it, as long as they
        keep its notices/ folder whole; and in each Outfit release that
        publishes this ruby, at

          #{bundle}
      WHERE
    end

    # The folder of the ruby's notices/sources/ that holds +component+'s
    # source, or nil when the ruby does not carry it.
    private def in_ruby(component)
      source = @report.present.find { |entry| entry.kind == "source" && entry.source == component.source }
      path = source && @report.owned(source).first
      path && "#{File.dirname(path)}/"
    end

    # The components, but LGPL shared libraries, whose source Outfit
    # publishes because their licenses ask for it: an LGPL library linked
    # into another component, that component, and a component under a
    # license that asks for its source, such as the Common Public License;
    # and the parts of components the ruby carries the source of
    # (SourceBundle::RUBY).
    private def published(present)
      components = present.select { |component| component.source && !%w[shared_library source].include?(component.kind) && !relinked?(component) }
      parts = present.flat_map { |component| @report.legal(component) }.select { |part| LicenseAudit.category(part.license) == :source_in_ruby }
      return [] if components.empty? && parts.empty?

      bundle = release_bundle
      [
        "SOURCE THAT OUTFIT PUBLISHES",
        "",
        *components.map { |component| published_entry(component, bundle) },
        *parts.map { |part| carried_entry(part, bundle) },
      ]
    end

    # Where the ruby, and each release that publishes it, carries the
    # source of +part+, as Ruby's source holds it.
    private def carried_entry(part, bundle)
      release = "; and in each Outfit release that publishes this ruby, at\n\n  #{bundle}\n"
      <<~CARRIED
        The code of Ruby's #{part.name} is licensed under
        #{part.license}. Its source code, as Ruby's source holds it, is in
        this ruby, in

          #{SourceBundle::RUBY}/

        which whoever passes this ruby on passes on with it, as long as they
        keep its notices/ folder whole#{release}
      CARRIED
    end

    private def published_entry(component, bundle)
      <<~PUBLISHED
        #{component.name}, version #{component.version}, is licensed under
        #{component.license}. It ships as #{component.ships}.
        #{where_source(component, bundle)}
        and its authors publish it at #{component.download}.

      PUBLISHED
    end

    # The texts of each folder of notices a component names, and then the
    # text of each license the ruby holds that those don't include
    # (Texts).
    private def texts(present)
      folders = present.flat_map { |component| Array(component.notice) }.uniq.sort
      gem_folders = present.filter_map { |component| component.gem_dir && @map.fetch("gems", {}).dig(component.name[/\A\S+/], "notice") }
      given = (folders + gem_folders).uniq.flat_map { |folder| notice_texts(folder).map { |name, text| ["#{folder}/#{name}", text] } }
      shown = given.map(&:first)
      licenses = held.filter_map { |id| (path = @texts.path(id)) && !shown.include?(path) && [path, @texts.text(id).to_s] }.uniq(&:first)
      (given + licenses + words(present, shown + licenses.map(&:first))).map { |path, text| "=== #{path}\n\n#{text.strip}\n" }
    end

    # The words that give the terms of the components' source files, as the
    # files have them (Terms), each under its license, but those that are a
    # text among +shown+.
    private def words(present, shown)
      carried = present.flat_map { |component| @report.credits[component.id]&.terms || [] }.uniq.select { |term| term.carry && !shown.include?(term.path) }
      carried.sort_by { |term| [term.license.to_s, term.words] }.map { |term| ["#{term.license || term.why}, in source files", term.words] }
    end

    # The license texts in +folder+ of the notices, by file name, and in
    # Ruby's folder, Ruby's LEGAL.
    private def notice_texts(folder)
      texts = Dir.glob(File.join(@notices, folder, "*")).to_h { |path| [File.basename(path), File.read(path, encoding: "UTF-8")] }
      (folder == RUBY) ? texts.merge("LEGAL" => @legal) : texts
    end
  end
end
