# frozen_string_literal: true

# SPDX-FileComment: Adapted from tasks/license_audit/notices.rb on Fledge's
#   spike/permissive branch (58edf27d27912d062ccfa5c4960533a220c9eb24).
class LicenseAudit
  # The NOTICES.txt a runtime ships in notices/, written from the audit's
  # Report: every component, its license, how it ships and where its
  # source is; where the source of Fledge's own files is; for each LGPL
  # library, what its recipient may do and where its exact source is,
  # first in the app's own notices/sources/ and then in the releases;
  # then the full text of every license, so the file stands alone when
  # it is copied out of the app, as the release copies it.
  #
  # It names no version of Fledge's, so that every release whose runtime
  # is built from the same files publishes it unchanged: Fledge's own
  # files are named by the +commit+ that built the runtime, and a
  # release's source bundle by its file name with VERSION in it, which the
  # header says how to read.
  #
  # A license text comes from the component's folder in runtime/notices/
  # (copied in below), from the license files a bundled gem ships in its
  # own folder, or, for a default gem, from Ruby's own COPYING and LEGAL.
  # #missing lists the components whose text none of these holds, which
  # RuntimeBuilder refuses to ship.
  #
  # With +archive+, the file is Fledge's own Ruby archive's
  # (tasks/ruby_archive.rb): it speaks of the archive and no app, and
  # names no release's source bundle, since the pre-release that holds
  # the archive holds no other file; each LGPL library's source is in the
  # archive's own notices/sources/.
  class Notices
    NOTICES = File.join(ROOT, "runtime", "notices")
    RELEASES = "https://github.com/setdef/Fledge/releases/download"
    LICENSE_FILE = /\A(?:LICEN[CS]E|COPYING|BSDL|MIT-LICENSE|PSFL|LEGAL|license_of_)/i
    RUBY_LICENSES = ["Ruby", "Ruby OR BSD-2-Clause", "BSD-2-Clause OR Ruby"].freeze
    # The component of runtime/licenses.yml whose files are Fledge's
    # RubyGems defaults, and on a desktop, where it lists the launcher
    # among its binaries, the launcher too; a phone runtime has none.
    LAUNCHER = "fledge"

    def initialize(report, commit:, map:, archive: false)
      @archive = archive
      @report = report
      @commit = commit
      @map = map
      @legal = File.read(File.join(NOTICES, "ruby", "LEGAL"), encoding: "UTF-8")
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
        *first_party(present),
        *lgpl(present),
        *published(present),
        "LICENSE TEXTS",
        "",
        *texts(present),
      ].join("\n")
    end

    # The file name of the LGPL source bundle for +platform+'s runtime at
    # +version+, or its copyleft runtime's with +copyleft+, a release
    # asset beside the runtime.
    def self.source_bundle(version, platform, copyleft: false)
      "fledge-runtime-#{version}-#{platform}#{'-copyleft' if copyleft}-lgpl-sources.tar.gz"
    end

    private def header(present)
      return archive_header if @archive

      intro = <<~HEADER
        The Fledge runtime in this app

        This app was built with Fledge (https://github.com/setdef/Fledge),
        which copied a Ruby runtime into it. The runtime is the work of the
        people below, under the licenses named. The full text of each license
        is at the end of this file. notices/sbom.spdx.json, an SPDX 2.3
        software bill of materials, lists every file of the runtime with its
        checksums, and what each compiled file links.

        The app's own code, and the gems its developer added, are not listed
        here: their licenses are for the app's developer to give.

      HEADER
      return intro unless present.any? { |component| component.source && component.kind != "source" }

      intro + <<~VERSION
        Where a file's name below says VERSION, read it as the version of a
        Fledge release that publishes this runtime. The release of the
        Fledge that built this app is one: the first line of the app's
        fledge.cfg names its version.

      VERSION
    end

    private def archive_header
      <<~HEADER
        Fledge's own build of Ruby in this archive

        This archive holds a Ruby that Fledge (https://github.com/setdef/Fledge)
        built at its commit #{@commit}. Ruby, and the libraries compiled into
        it or shipped beside it, are the work of the people below, under the
        licenses named. The full
        text of each license is at the end of this file. notices/sbom.spdx.json,
        an SPDX 2.3 software bill of materials, lists every file of the archive
        with its checksums, and what each compiled file links.

        The gems the archive's owner installs later are not listed here: their
        licenses are for whoever installs them.

      HEADER
    end

    private def entry(component)
      text_at = license_text(component)
      <<~ENTRY
        #{component.name}
          Version: #{component.version}
          License: #{component.license}
          Ships as: #{component.ships}
          Source: #{component.download}
          License text: #{text_at || 'MISSING'}
      ENTRY
    end

    private def license_text(component)
      return "#{Array(component.notice).join('/, ')}/, below" if component.notice
      return gem_text(component) if component.gem_dir
      return "none required (#{component.license})" if component.license.include?(" WITH ")

      nil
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

    # Fledge's own files, such as the launcher, are MIT, which asks that
    # its copyright notice and permission notice go with every copy: this
    # names the files, and the LICENSE TEXTS below carry Fledge's LICENSE.
    private def first_party(present)
      ours = present.select(&:first_party)
      return [] if ours.empty?

      files = ours.flat_map { |component| @report.owned(component) }.map { |path| "  #{path}" }.join("\n")
      [
        "FLEDGE'S OWN FILES",
        "",
        <<~OURS,
          These files are Fledge's own work, copyright 2026 setdef, under the
          MIT License (its text is below, as fledge/LICENSE). #{started(ours)}

          #{files}

          Their source is Fledge's, at the commit that built this runtime:

            https://github.com/setdef/Fledge/tree/#{@commit}

        OURS
      ]
    end

    # Which of Fledge's files +ours+ starts the app: on a desktop the
    # launcher, the first, which fledge build renames for the app, and
    # which LAUNCHER lists among its binaries there; on a phone, which
    # has no launcher, the embedding API, through which the app's host
    # starts Ruby.
    private def started(ours)
      launcher = ours.any? { |component| component.id == LAUNCHER && !component.binaries.empty? }
      return "The program the\napp's user runs is the first, renamed for the app:" if launcher

      "The app's host,\nwhich its developer builds, starts Ruby through them:"
    end

    private def lgpl(present)
      libraries = present.select { |component| component.kind == "shared_library" && component.license.include?("LGPL") }
      return [] if libraries.empty?

      bundle = release_bundle
      [
        "LIBRARIES UNDER THE GNU LESSER GENERAL PUBLIC LICENSE",
        "",
        *libraries.map { |library| lgpl_entry(library, bundle) },
      ]
    end

    # Where each release that publishes the runtime keeps its source
    # bundle, with VERSION for the release's version, which the header
    # says how to read; an archive has none.
    private def release_bundle
      "#{RELEASES}/vVERSION/#{Notices.source_bundle('VERSION', @report.platform, copyleft: @report.copyleft)}" unless @archive
    end

    private def lgpl_entry(library, bundle)
      files = @report.owned(library).map { |path| "  #{path}" }.join("\n")
      <<~LGPL
        #{library.name}, version #{library.version}, is licensed under
        #{library.license}.
        It is not part of #{@archive ? "Ruby's" : "this app's"} own code: it ships as its own shared
        library, which #{@archive ? 'bin/ruby' : 'the app'} loads when it starts:

        #{files}

        You may replace that file with another build of the library, including
        one you modified, as long as it keeps the same interface, and #{@archive ? 'Ruby' : 'the app'}
        will use it. #{where_source(library, bundle)}
        and its authors publish it at #{library.download}.

      LGPL
    end

    # Where +component+'s complete source is, and how this copy was built
    # from it: in the app's own notices/sources/, when the runtime
    # carries it there (SourceBundle), and in each release's +bundle+.
    private def where_source(component, bundle)
      folder = in_app(component)
      return in_archive(folder) if @archive

      return "Its complete source code, and how this copy was built from it,\nare in each Fledge release that publishes this runtime, at\n\n  #{bundle}\n" unless folder

      <<~WHERE
        Its complete source code, and how this copy was built from it,
        are in this app, in

          #{folder}

        which whoever passes this app on passes on with it, as long as they
        keep this app's notices/ folder whole; and in each Fledge release
        that publishes this runtime, at

          #{bundle}
      WHERE
    end

    private def in_archive(folder)
      <<~WHERE
        Its complete source code, and how this copy was built from it,
        are in this archive, in

          #{folder}

        which whoever passes this archive on passes on with it, as long as they
        keep its notices/ folder whole;
      WHERE
    end

    # The folder of the app's notices/sources/ that holds +component+'s
    # source, or nil when the runtime does not carry it.
    private def in_app(component)
      source = @report.present.find { |entry| entry.kind == "source" && entry.source == component.source }
      path = source && @report.owned(source).first
      path && "#{File.dirname(path)}/"
    end

    # The components, but LGPL shared libraries, whose source Fledge
    # publishes because their licenses ask for it: an LGPL library linked
    # into another component, that component, and NSIS, whose LZMA module
    # is under the Common Public License. Each is in an
    # installer, never in the app's own folder: AppImage's runtime and
    # what it links, or NSIS's stub, at the front of the app's setup
    # program.
    private def published(present)
      components = present.select { |component| component.source && !%w[shared_library source].include?(component.kind) }
      return [] if components.empty?

      bundle = release_bundle
      [
        "SOURCE THAT FLEDGE PUBLISHES FOR THIS APP'S INSTALLER",
        "",
        *components.map { |component| published_entry(component, bundle) },
      ]
    end

    private def published_entry(component, bundle)
      <<~PUBLISHED
        #{component.name}, version #{component.version}, is licensed under
        #{component.license}. It ships as #{component.ships}.
        #{where_source(component, bundle)}
        and its authors publish it at #{component.download}.

      PUBLISHED
    end

    private def texts(present)
      folders = present.flat_map { |component| Array(component.notice) }.uniq.sort
      gem_folders = present.filter_map { |component| component.gem_dir && @map.fetch("gems", {}).dig(component.name[/\A\S+/], "notice") }
      (folders + gem_folders).uniq.flat_map do |folder|
        notice_files(folder).map { |path| "=== #{folder}/#{File.basename(path)}\n\n#{File.read(path, encoding: 'UTF-8').strip}\n" }
      end
    end

    private def notice_files(folder)
      return [File.join(ROOT, "LICENSE")] if folder == "fledge"

      Dir.glob(File.join(NOTICES, folder, "*"))
    end
  end
end
