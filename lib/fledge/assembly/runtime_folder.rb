# frozen_string_literal: true

require "fileutils"
require_relative "../archive"
require_relative "../error"
require_relative "../runtime_contents"

module Fledge
  class Assembly
    # A runtime archive, unpacked for one app: its one top folder, sorted
    # into what the app holds, its launchers, and the tools only the build
    # uses. It refuses an archive that is not a Fledge
    # runtime, and one whose files the app's own would collide with.
    class RuntimeFolder # :nodoc:
      # The libraries of Ruby itself, which an app's own mkmf links its
      # checks against: the static libruby, and on Windows the import
      # library of Ruby's DLL.
      RUBYS_OWN_LIBRARY = /\A(?:libruby.*-static|lib.*-ruby.*\.dll)\.a\z/

      # Unpacks the runtime archive at +path+ into +work+, for
      # +platform+'s app whose programs are named +app_names+: all of it,
      # or with +only+, those of the names in its top folder that it has,
      # such as its launchers and tools.
      def initialize(path, platform:, app_names:, work:, only: [])
        @path = path
        @platform = platform
        @app_names = app_names
        unpacked = Archive.unpack(path, into: File.join(work, "runtime"), only: members(only))
        tops = Dir.children(unpacked).sort
        raise Error, "#{path} is not a Fledge runtime: it holds both #{tops[0]}/ and #{tops[1]}" if tops.size > 1

        @top = File.join(unpacked, tops.first.to_s)
      end

      # The paths in the archive of the names +only+ in its top folder that
      # it holds.
      private def members(only)
        return [] if only.empty?

        names = Archive.names(@path).map { |name| name.chomp("/") }
        top = names.first.to_s[%r{\A[^/]+}]
        only.map { |name| "#{top}/#{name}" } & names
      end

      # The path of the runtime's launcher named +name+ (before the
      # platform's extension). Raises Fledge::Error when it has none.
      def launcher(name)
        program = @platform.executable(name)
        path = File.join(@top, program)
        File.file?(path) or raise Error, "#{@path} is not a Fledge runtime: it has no #{program}"
        path
      end

      # The runtime's tools folder, or +nil+ when it has none.
      def tools
        path = File.join(@top, TOOLS)
        File.directory?(path) ? path : nil
      end

      # Moves everything the app holds of the runtime, which is all of it
      # but its launchers, its tools folder, the description of its
      # Ruby that fledge build reads (RuntimeContents::DESCRIPTION), and
      # what it holds for compiling gems (#for_compiling), into +folder+,
      # once nothing of the app's could collide with it.
      def move_into(folder)
        FileUtils.mkdir_p(folder)
        FileUtils.rm_rf(for_compiling)
        held.each { |name| FileUtils.mv(File.join(@top, name), File.join(folder, name)) }
      end

      # The headers, static libraries, and pkg-config files of the
      # libraries the runtime's Ruby was built with, which fledge build
      # compiles a gem against: every header beside
      # Ruby's own folder of them, every static library but the libruby
      # an app's own mkmf links its checks against, and the pkg-config
      # files. No running Ruby code reads them. On Windows they are in
      # the runtime's ruby folder, where Ruby's prefix is.
      private def for_compiling
        prefix = @platform.windows? ? File.join(@top, "ruby") : @top
        include = Dir.glob(File.join(prefix, "include", "*")).reject { |path| File.basename(path).start_with?("ruby-") }
        static = Dir.glob(File.join(prefix, "lib", "*.a")).reject { |path| File.basename(path).match?(RUBYS_OWN_LIBRARY) }
        [*include, *static, *Dir.glob(File.join(prefix, "lib", "pkgconfig"))]
      end

      private def held
        launchers = [LAUNCHER, WINDOWED_LAUNCHER].map { |name| @platform.executable(name) }
        names = Dir.children(@top).sort - launchers - [TOOLS, RuntimeContents::DESCRIPTION]
        names.each { |name| check(name) }
      end

      private def check(name)
        raise Error, "#{@path} is not a Fledge runtime: it holds an app folder" if name == "app"
        raise Error, "#{@path} is not a Fledge runtime: it holds a #{CONFIG}" if name == CONFIG
        taken = @app_names.find { |app_name| name.casecmp?(@platform.executable(app_name)) }
        return unless taken

        raise Error, "an app named #{taken} would collide with the runtime's #{name}. Give it another name."
      end
    end
  end
end
