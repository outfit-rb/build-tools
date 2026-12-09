# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require_relative "archive"
require_relative "cache_tag"
require_relative "desktop_entry"
require_relative "entry"
require_relative "error"
require_relative "installers"
require_relative "mac_bundle"
require_relative "native_build/floors"
require_relative "platform"
require_relative "signing"
require_relative "version"
require_relative "windows_resources"
require_relative "assembly/build_tools"
require_relative "assembly/runtime_folder"

module Fledge
  # Puts one app into one platform's runtime: a folder and its archive.
  #
  # A runtime archive holds a launcher named +launcher+ (+launcher.exe+
  # on Windows, beside +launcherw.exe+ for windowed apps) beside the Ruby
  # it embeds. A built app is that runtime with the launcher renamed to
  # the app's name, the app's project copied into its +app+ folder, and a
  # CONFIG beside the launcher that tells it which program in +app+ to run
  # and, for a project with a Gemfile, which Gemfile to set up.
  # The app's identity goes in as each operating system reads it: on
  # Windows, into the program's own resources
  # (Fledge::WindowsResources); for a windowed app on macOS, as an
  # <tt>.app</tt> bundle that holds all of it (Fledge::MacBundle); for a
  # windowed app on Linux, as a desktop entry and icons beside the program
  # (Fledge::DesktopEntry). It is written twice: as
  # <tt>OUT/NAME-PLATFORM/</tt>, to try, and as
  # <tt>OUT/NAME-PLATFORM.tar.gz</tt> (<tt>.zip</tt> for Windows), to
  # ship; and a windowed app's installers (Fledge::Installers) are
  # written beside them, from the folder, with the installer files the
  # runtime keeps in its +tools+ folder, which no app holds unless its
  # <tt>fledge.kdl</tt> sets +build-tools+ (Assembly::BuildTools): then
  # the app carries them, after its code is signed, as the runtime has
  # them, for <tt>fledge build --from</tt>.
  #
  # This class unpacks the runtime with tar (Fledge::Archive), moves it
  # into the folder, adds CONFIG, the app's project, and the files the
  # build adds (the app's gems), and places the launcher last, once
  # everything it must describe or seal is there, and signs what it signs;
  # then it writes the installers, has Apple notarize a macOS app when
  # the build notarizes (Fledge::Notary), so that the archive carries
  # the ticket stapled to its bundle, and packs the
  # folder with tar, which keeps the permissions and symlinks the runtime
  # was built with, as the platform names its archive
  # (Fledge::Platform#archive_extension). Each platform is built on its
  # own computer, whose disk keeps what its archive needs. It
  # refuses to let an added file replace one the runtime holds, replaces
  # a previous build of the same app and platform, and removes what it
  # wrote if the build fails.
  #
  # Use it once per target in <tt>fledge build</tt>.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   platform = Fledge::Platform.find("x86_64-linux")
  #   Fledge::Assembly.new(
  #     app: Fledge::App.at("examples/hello"),
  #     platform:,
  #     runtime: Fledge::Runtimes.new.archive(platform),
  #     out: File.expand_path("dist")
  #   ).call
  #   # => "/path/to/dist/Hello-x86_64-linux.tar.gz"
  #--
  # SPDX-SnippetEnd
  #++
  class Assembly
    # The launcher's name inside a runtime archive, before the platform
    # adds an extension.
    LAUNCHER = "launcher"

    # The windowed launcher's name inside a Windows runtime, before its
    # extension: a GUI-subsystem program, named as RubyInstaller names
    # +rubyw.exe+ beside +ruby.exe+.
    WINDOWED_LAUNCHER = "launcherw"

    # The runtime's folder of what fledge build runs or copies and no app
    # holds: the AppImage runtime in a Linux runtime, and rcedit and NSIS
    # in a Windows one.
    TOOLS = "tools"

    # The file beside the launcher that says what it runs. The launcher
    # reads it as Python reads the pyvenv.cfg beside its interpreter (PEP
    # 405): lines of <tt>key = value</tt>.
    CONFIG = "fledge.cfg"

    # The comment in CONFIG of an app built on its platform's copyleft
    # runtime (ADR 108), which <tt>fledge build --from</tt> reads
    # (Fledge::BuiltApp), so that an app built from it keeps that runtime.
    COPYLEFT = "# Built on its platform's copyleft runtime."

    # Creates the assembly.
    #
    # [app] The Fledge::App to ship.
    # [platform] The Fledge::Platform the runtime is for.
    # [runtime] The path of the runtime archive.
    # [out] The folder builds go to, as an absolute path.
    # [app_files] Contents for files in the app's folder, by path relative
    #             to it, in place of the project's own file at that path or
    #             beside the rest.
    # [files] More entries for the built folder, with paths relative to
    #         it, which may not replace anything the runtime holds.
    # [signing] The signer (Fledge::Signing.for) that signs the app's code
    #           once everything is in it, and its installers, or +nil+
    #           for an unsigned build.
    # [from] The Fledge::BuiltApp whose runtime and gems the app takes in
    #        place of the runtime archive's (<tt>fledge build --from</tt>),
    #        or +nil+; +runtime+ is then that app's path.
    # [bundler] The version of the Bundler the app runs with in place of
    #           the runtime's own, which +files+ install
    #           (Fledge::AppGems#bundler), or +nil+ for the runtime's.
    # [visual_c_runtime] The DLLs of Microsoft's Visual C++ runtime the
    #                    gems need and the app does not carry, which the
    #                    launcher looks for in System32
    #                    (Fledge::AppGems#visual_c_runtime).
    # [log] Where warnings go, such as standard error, or +nil+ for
    #       nowhere.
    def initialize(app:, platform:, runtime:, out:, app_files: {}, files: [], signing: nil, from: nil, bundler: nil, visual_c_runtime: [],
      log: nil
    )
      @app = app
      @bundler = bundler
      @visual_c_runtime = visual_c_runtime
      @log = log
      @from = from
      @platform = platform
      @runtime = runtime
      @out = out
      @app_files = app_files
      @files = files
      @installers = [] # : Array[String]
      @signing = signing
    end

    # The paths of the installers #call wrote, after it has run, such as
    # <tt>OUT/NAME-PLATFORM.dmg</tt>; empty for an app that has none.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   assembly.call
    #   assembly.installers # => ["/path/to/dist/Hello Window-x86_64-linux.AppImage"]
    #--
    # SPDX-SnippetEnd
    #++
    attr_reader :installers

    # The built app's folder and archive name: <tt>NAME-PLATFORM</tt>.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   assembly.base_name # => "Hello-x86_64-linux"
    #--
    # SPDX-SnippetEnd
    #++
    def base_name
      "#{@app.name}-#{@platform}"
    end

    # Writes the built app's folder and archive, and returns the
    # archive's path. Raises Fledge::Error when the runtime is not a
    # Fledge runtime, the app's name collides with a file in it, or an
    # added file would replace one of the runtime's.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   assembly.call # => "/path/to/dist/Hello-x86_64-linux.tar.gz"
    #--
    # SPDX-SnippetEnd
    #++
    def call
      @app.programs.each do |program|
        executable = @platform.executable(program.name)
        taken_names = { "app" => "its own app folder", CONFIG => "the file that says what it runs" }
        taken_names[TOOLS] = "the tools it carries" if @app.config.build_tools
        taken_names.each do |taken, what|
          raise Error, "an app named #{program.name} would collide with #{what}. Give it another name." if executable.casecmp?(taken)
        end
      end

      build
    end

    # The contents of CONFIG for the app: its entry point, and its
    # Gemfile when it has one, relative to the +app+ folder, the Bundler
    # it runs when that is not the runtime's own, and its identifier when
    # it has one, which the Windows launcher makes its AppUserModelID. Its first line, a comment the launcher skips, names
    # the Fledge release and the platform the app was built with, which
    # <tt>fledge build --from</tt> reads (Fledge::BuiltApp); on glibc
    # Linux a second comment names the glibc the app needs (#glibc),
    # which <tt>--from</tt> reads too, so that it need not read the
    # compiled files again with a tool its computer may lack.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   assembly.launch_config.lines.first
    #   # => "# Written by fledge build 0.5.0 for x86_64-linux: what this app's program runs.\n"
    #   assembly.launch_config.lines.drop(1)
    #   # => ["entry = exe/my_cool_app\n", "gemfile = Gemfile\n"]
    #--
    # SPDX-SnippetEnd
    #++
    def launch_config
      Assembly.launch_config(@app, system_libraries: @app.config.system_libraries(@platform.os),
        system_typelibs: @app.config.system_typelibs(@platform.os), visual_c_runtime: @visual_c_runtime,
        built: "#{VERSION} for #{@platform}", bundler: @bundler, glibc:, copyleft: @app.config.copyleft_runtime?(@platform.os))
    end

    # The glibc the app needs on glibc Linux, which its <tt>.deb</tt>
    # depends on, or +nil+ on another platform: the newest that any of
    # the files the build adds to the runtime needs, the project's and
    # the gems', and at least the runtime's floor, to which the runtime's
    # build holds its own files (NativeBuild::Floors.glibc). An app built
    # from another (+from+) has that app's gems, whose glibc it recorded
    # (BuiltApp#glibc), so only its new project's files are read: a
    # project with no compiled file needs no tool that reads them.
    private def glibc
      return @glibc if defined?(@glibc)

      from = @from
      floor = from ? from.glibc : @platform.glibc_minimum
      @glibc = NativeBuild::Floors.glibc([*app_entries, *(from ? [] : @files)], @platform, floor:)
    end

    # The contents of CONFIG for +app+ (#launch_config), which the
    # launcher reads, and on a phone the embedding API's
    # <tt>fledge_ruby_run_app</tt>, whose first line says it was
    # written by +writer+, the command a person typed, and, given +built+,
    # which release and for which platform, such as
    # <tt>0.5.0 for x86_64-linux</tt>. A phone's project says
    # <tt>fledge ios project</tt> or <tt>fledge android project</tt>,
    # which MobilePlatform#project_command answers. Given
    # +bundler+, a version, it names the Bundler the app's gems are set up
    # with, which the build installed in the runtime's gem folder, in place
    # of the runtime's own. Given +visual_c_runtime+, the DLLs of
    # Microsoft's Visual C++ runtime the gems need and the app does not
    # carry, the Windows launcher looks for each in System32 before Ruby
    # starts, as the Linux launcher looks for +system_libraries+, and then
    # has libgirepository load each of +system_typelibs+. Given +glibc+,
    # a version, its second line, a comment too, says the app needs that
    # glibc or a newer one: the launcher refuses a key it does not know,
    # and skips a comment, so an app's runtime need not know the line.
    # Given +copyleft+, a comment after those, COPYLEFT, says the app was
    # built on its platform's copyleft runtime.
    # Raises
    # Fledge::Error for a program or Gemfile whose name the file cannot
    # hold.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Assembly.launch_config(Fledge::App.at("examples/hello")).lines.last
    #   # => "entry = main.rb\n"
    #--
    # SPDX-SnippetEnd
    #++
    #
    # An app of several programs keeps its Gemfile at the top
    # and gives each program a section headed by the program's name, which
    # the launcher matches with its own file name:
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   puts Fledge::Assembly.launch_config(Fledge::App.at("test/fixtures/programs")).lines.drop(1).join
    #   # [Shared Save]
    #   # entry = window.rb
    #   # identifier = com.setdef.fledge.SharedSave
    #   #
    #   # [shared-save]
    #   # entry = bin/shared-save
    #--
    # SPDX-SnippetEnd
    #++
    def self.launch_config(app, system_libraries: [], system_typelibs: [], visual_c_runtime: [], built: nil, writer: "fledge build", bundler: nil, glibc: nil,
      copyleft: false
    )
      by = built ? "#{writer} #{built}" : writer
      notes = [("# Needs glibc #{glibc} or newer, the newest any of its compiled files needs." if glibc), (COPYLEFT if copyleft)]
      needs = notes.compact.map { |note| "#{note}\n" }.join
      programs = app.programs
      shared = library_config(system_libraries, system_typelibs, visual_c_runtime)
      return "# Written by #{by}: what this app's program runs.\n#{needs}#{single_config(app, shared, bundler)}" if programs.size == 1

      lines = [*bundle_config(app, bundler), *shared]
      lines << "" unless lines.empty?
      programs.each do |program|
        lines.push("[#{program.name}]", "entry = #{config_value(program.entry)}")
        identifier = program.identity.identifier
        lines << "identifier = #{identifier}" if identifier
        lines << ""
      end
      "# Written by #{by}: what this app's programs run.\n#{needs}#{lines.join("\n").chomp}\n"
    end

    private_class_method def self.single_config(app, shared, bundler) # :nodoc:
      lines = ["entry = #{config_value(app.entry)}", *bundle_config(app, bundler)]
      identifier = app.identity.identifier
      lines << "identifier = #{identifier}" if identifier
      "#{[*lines, *shared].join("\n")}\n"
    end

    # The lines that name the libraries the launcher looks for before
    # Ruby starts: +system_libraries+ and +system_typelibs+ from the Linux
    # distribution, and the Visual C++ runtime's DLLs,
    # +visual_c_runtime+, in System32.
    private_class_method def self.library_config(system_libraries, system_typelibs, visual_c_runtime) # :nodoc:
      lines = [] # : Array[String]
      lines << "system_libraries = #{system_libraries.join(' ')}" unless system_libraries.empty?
      lines << "system_typelibs = #{system_typelibs.join(' ')}" unless system_typelibs.empty?
      lines << "visual_c_runtime = #{visual_c_runtime.join(' ')}" unless visual_c_runtime.empty?
      lines
    end

    # The lines that name +app+'s Gemfile, if it has one, and +bundler+.
    private_class_method def self.bundle_config(app, bundler) # :nodoc:
      gemfile = app.gemfile or return []

      lines = ["gemfile = #{config_value(gemfile)}"]
      lines << "bundler = #{bundler}" if bundler
      lines
    end

    private_class_method def self.config_value(path) # :nodoc:
      if path.match?(/[\r\n]/) || path != path.strip
        raise Error, "#{path.inspect} can't be an app's program or Gemfile: its name begins or ends with a space, or holds a line break"
      end

      path
    end

    # The entries of the built app's +app+ folder, with paths relative to
    # the folder that holds it: the folder, +app+'s project (but each
    # absolute path in +skip+), with the contents +app_files+ gives in
    # place of a file's own, and then the files of +app_files+ the project
    # does not have.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Assembly.app_entries(Fledge::App.at("examples/hello"), {}, skip: []).map(&:path)
    #   # => ["app", "app/fledge.kdl", "app/main.rb"]
    #--
    # SPDX-SnippetEnd
    #++
    def self.app_entries(app, app_files, skip:)
      remaining = app_files.dup
      entries = app.entries(skip:).map do |entry|
        content = remaining.delete(entry.path)
        entry = entry.with(content:) if content && entry.type == :file
        entry.with(path: "app/#{entry.path}")
      end
      [Entry.directory("app"), *entries, *remaining.map { |path, content| Entry.file("app/#{path}", content) }]
    end

    private def build
      remove_output
      CacheTag.make_folder(@out)
      Dir.mktmpdir(".fledge-build-", @out) do |work|
        runtime = runtime_folder(work)
        bundle = MacBundle.for(@app.identity, platform: @platform, folder:, build: @app.config.macos&.build)
        contents = bundle ? bundle.resources : folder
        runtime.move_into(contents)
        File.write(File.join(contents, CONFIG), launch_config)
        copy_app(contents)
        @files.each { |entry| add(contents, entry) }
        tools = runtime.tools
        finish(bundle, runtime, tools)
        BuildTools.new(runtime, platform: @platform).copy_into(contents) if @app.config.build_tools
        @installers = Installers.write_all(@app, @platform, folder:, tools:, signing: @signing, glibc:)
        notarize(bundle)
        Archive.pack(folder, to: archive)
      end
      archive
    rescue
      remove_output
      raise
    end

    # The runtime, unpacked into +work+: the archive's, or the runtime of
    # the app the build is from.
    private def runtime_folder(work)
      app_names = [@app.name, *@app.programs.map(&:name)].uniq
      from = @from
      from ? from.unpack(app_names:, work:) : RuntimeFolder.new(@runtime, platform: @platform, app_names:, work:)
    end

    # Places a copy of the runtime's launcher for +program+ in +into+:
    # on Windows with the program's resources in it, which the rcedit in
    # +tools+ writes; on Linux, after a windowed program's desktop entry.
    private def place_launcher(runtime, program, tools, into: folder)
      path = File.join(into, @platform.executable(program.name))
      raise Error, "an app named #{program.name} would collide with the runtime's #{File.basename(path)}. Give it another name." if File.exist?(path) || File.symlink?(path)

      FileUtils.cp(runtime.launcher(launcher_name(program)), path, preserve: true)
      identity = program.identity
      WindowsResources.apply(path, identity:, tools:) if @platform.windows?
      desktop(identity) if @platform.os == "linux" && identity.windowed?
      path
    end

    # Writes the desktop entry and icons of the windowed Linux program
    # whose identity is +identity+, and names on the log each size of
    # Icon::LINUX its icon has no PNG for, since a desktop then scales
    # the nearest one.
    private def desktop(identity)
      DesktopEntry.new(identity).entries.each { |entry| add(folder, entry) }
      icon = identity.icon
      missing = icon ? icon.linux_missing : [] # : Array[Integer]
      return if missing.empty?

      files = missing.map { |size| "#{icon&.name}-#{size}.png" }
      @log&.puts "fledge build: warning: the icon has no #{files.join(', ')}, so Linux desktops scale the nearest size there is"
    end

    # Writes +entry+, whose path is relative to +root+, unless it is a
    # folder already there; any other entry already there is the
    # runtime's, which nothing the build adds may replace.
    private def add(root, entry)
      target = File.join(root, entry.path)
      return if entry.type == :directory && File.directory?(target)
      raise Error, "#{entry.path} is in #{@runtime} already, so the build can't add its own" if File.exist?(target) || File.symlink?(target)
      if entry.type == :symlink && @platform.windows?
        raise Error, "#{base_name}/#{entry.path} is a symbolic link, which a .zip for Windows cannot hold. Replace it with what it points to."
      end

      entry.write_into(root)
    end

    # Makes a copy of +runtime+'s launcher each of the app's programs,
    # last of all, and signs what the build signs: the bundle, which
    # seals the rest, or the app's folder.
    #
    # A bundle's program is the windowed one (App#main); a console program
    # beside it lives in the bundle's +MacOS+ folder, as a bundle's helper
    # tools do, linked from the app's folder.
    private def finish(bundle, runtime, tools)
      unless bundle
        @app.programs.each { |program| place_launcher(runtime, program, tools) }
        @signing&.sign_folder(folder)
        return
      end

      main = @app.main
      helpers = @app.programs.reject { |program| program == main }
      macos = bundle.executables
      FileUtils.mkdir_p(macos)
      helpers = helpers.map { |program| place_launcher(runtime, program, tools, into: macos) }
      bundle.finish(runtime.launcher(LAUNCHER), helpers:, signing: mac_signing)
      helpers.each do |helper|
        File.symlink(File.join(File.basename(bundle.path), "Contents", "MacOS", File.basename(helper)), File.join(folder, File.basename(helper)))
      end
    end

    # Has Apple notarize the signed app, when the build notarizes: after
    # its disk image is written and signed, which is what is sent when
    # there is one, and before the archive, which then carries the
    # bundle with its ticket stapled.
    private def notarize(bundle)
      image = @installers.find { |path| path.end_with?(Installers::SUFFIX.fetch("dmg")) }
      mac_signing&.notary&.notarize(folder, bundle: bundle&.path, image:)
    end

    # The signer of a macOS app, when the build signs one.
    private def mac_signing
      signing = @signing
      signing if signing.is_a?(MacSigning)
    end

    # The runtime's launcher for +program+: the windowed one on Windows
    # for a windowed program, the one launcher elsewhere.
    private def launcher_name(program)
      (@platform.windows? && program.identity.windowed?) ? WINDOWED_LAUNCHER : LAUNCHER
    end

    private def folder
      File.join(@out, base_name)
    end

    private def archive
      "#{folder}#{@platform.archive_extension}"
    end

    private def remove_output
      FileUtils.rm_rf(folder)
      FileUtils.rm_f(archive)
      FileUtils.rm_f(Installers::SUFFIX.keys.map { |format| Installers.file_name(format, folder) })
    end

    # The project's entries in +app+ under +contents+ (Assembly.app_entries).
    private def copy_app(contents)
      app_entries.each { |entry| add(contents, entry) }
    end

    # The project's entries (Assembly.app_entries), read once.
    private def app_entries
      @app_entries ||= Assembly.app_entries(@app, @app_files, skip: [@out])
    end
  end
end
