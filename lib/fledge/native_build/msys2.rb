# frozen_string_literal: true

#--
# SPDX-SnippetBegin
# SPDX-License-Identifier: BSD-3-Clause
# SPDX-SnippetCopyrightText: 2007-2020, RubyInstaller Team
# SPDX-SnippetComment: The places MSYS2 is looked for, in their order, the
#   variables set for a gem's build, and the message when none is found,
#   from RubyInstaller::Build::Msys2Installation (iterate_msys_paths,
#   msys_apps_envvars, with_msys_install_hint, and enable_msys_apps) in
#   rubyinstaller2's lib/ruby_installer/build/msys2_installation.rb at
#   92a692c, rewritten as functions of what they read, for the Rubies
#   Fledge builds, which carry no RubyInstaller. The registry is read
#   through reg.exe, not win32/registry, and a variable's name in any
#   case. PKG_CONFIG_PATH starts with the runtime's folder of
#   pkg-config files, where it has one.
#++
module Fledge
  class NativeBuild
    # Where a gem's build on Windows finds MSYS2's compilers, and the
    # environment it builds in, as RubyInstaller's start-up sets them up
    # for <tt>gem install</tt> (<tt>RubyInstaller::Runtime.enable_msys_apps</tt>),
    # for a runtime's Ruby, which may carry no RubyInstaller. It looks in
    # the folder +MSYS2_PATH+ names, then +msys64+ and +msys32+ in the
    # Ruby's folder and then beside it, then <tt>C:\msys64</tt> and
    # <tt>C:\msys32</tt>, then each folder the MSYS2 installer recorded
    # among the current user's and then the computer's uninstall entries,
    # then each folder on +PATH+, then Scoop's MSYS2, and takes the first
    # that holds <tt>usr\bin\msys-2.0.dll</tt>. This file is part of
    # NativeBuild::SCRIPT, which the runtime's Ruby runs.
    module Msys2
      # What the build says when no MSYS2 is found, as RubyInstaller says it.
      MISSING = "MSYS2 could not be found. Please run 'ridk install'\nor download and install MSYS2 manually from https://msys2.org/"

      # The MSYS2 environment that compiles for each Windows platform: its
      # folder, its CPU, and its packages' name prefix.
      ENVIRONMENTS = {
        "x64-mingw-ucrt" => { folder: "ucrt64", carch: "x86_64", package_prefix: "mingw-w64-ucrt-x86_64" },
        "aarch64-mingw-ucrt" => { folder: "clangarm64", carch: "aarch64", package_prefix: "mingw-w64-clang-aarch64" },
      }.freeze

      # The folders whose +msys64+ and +msys32+ are looked in after the
      # Ruby's folder and the one it is in.
      DRIVES = %w[c:].freeze

      # The registry keys under which the MSYS2 installer records where it
      # installed.
      UNINSTALL_KEYS = [
        "SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall",
        "SOFTWARE\\WOW6432Node\\Microsoft\\Windows\\CurrentVersion\\Uninstall",
      ].freeze

      # The variables to set in +env+ for a gem of +platform+ to build
      # with the first MSYS2 found, its +PATH+ starting with +ruby_bin+.
      # +installed+ answers the installer's recorded folders, +scoop+
      # Scoop's MSYS2, and +locale+ the output of MSYS2's
      # <tt>locale -uU</tt> from its <tt>usr\bin</tt>, or +nil+; +topdir+
      # and +drives+ are as for find. Raises with MISSING when no MSYS2 is
      # found.
      def self.environment(env, platform:, ruby_bin:, topdir: RbConfig::TOPDIR, drives: DRIVES, installed: installed_msys2s,
        scoop: method(:scoop), locale: method(:locale)
      )
        root = find(env, topdir:, drives:, installed:, scoop:) or raise MISSING
        variables(env, root:, platform:, ruby_bin:, locale:)
      end

      # The first folder that holds an MSYS2, in the order the module
      # describes, with +topdir+ the Ruby's folder and +drives+ the folders
      # looked in after it and the one it is in (DRIVES), or +nil+. Each
      # place is asked only when those before it hold none.
      def self.find(env, topdir: RbConfig::TOPDIR, drives: DRIVES, installed: installed_msys2s, scoop: method(:scoop))
        beside = [topdir, File.dirname(topdir), *drives].flat_map { |folder| %w[msys64 msys32].map { |name| File.join(folder, name) } }
        places = [-> { [variable(env, "MSYS2_PATH"), *beside].compact }, installed, -> { variable(env, "PATH").to_s.split(";") }, scoop]
        places.lazy.flat_map(&:call).find { |place| !place.empty? && File.exist?(File.join(place, "usr", "bin", "msys-2.0.dll")) }
      end

      # The variables to set in +env+ for a gem of +platform+ to build with
      # the MSYS2 at +root+: its folders and the runtime's +ruby_bin+ first
      # on +PATH+, once; MSYSTEM and the variables MSYS2's shell sets for
      # it, with the +lib/pkgconfig+ folder beside +ruby_bin+ first in
      # +PKG_CONFIG_PATH+ where the runtime has one; MSYS2's own temporary folder when +TMP+ is unset or names a
      # folder outside ASCII, which gcc's temporary files fail in; and
      # +LANG+ from what +locale+ answers.
      def self.variables(env, root:, platform:, ruby_bin:, locale: method(:locale))
        system = ENVIRONMENTS.fetch(platform)
        prefix = "/#{system.fetch(:folder)}"
        chost = "#{system.fetch(:carch)}-w64-mingw32"
        msys_bin = windows(File.join(root, "usr", "bin"))
        old_path = variable(env, "PATH").to_s
        path = [*variable(env, "RIDK_USE_PATH"), windows(ruby_bin), windows(File.join(root, system.fetch(:folder), "bin")), msys_bin].join(";")
        lang = locale.call(msys_bin)
        runtime_pkgconfig = File.join(File.dirname(ruby_bin), "lib", "pkgconfig")
        {
          "PATH" => old_path.include?(path) ? old_path : "#{path};#{old_path}",
          "RI_DEVKIT" => windows(root),
          "MSYSTEM" => system.fetch(:folder).upcase,
          "PKG_CONFIG_PATH" => [*(runtime_pkgconfig if File.directory?(runtime_pkgconfig)), "#{prefix}/lib/pkgconfig:#{prefix}/share/pkgconfig"].join(";"),
          "ACLOCAL_PATH" => "#{prefix}/share/aclocal:/usr/share/aclocal",
          "MANPATH" => "#{prefix}/share/man",
          "MINGW_PACKAGE_PREFIX" => system.fetch(:package_prefix),
          "MSYSTEM_PREFIX" => prefix,
          "MSYSTEM_CARCH" => system.fetch(:carch),
          "MSYSTEM_CHOST" => chost,
          "MINGW_CHOST" => chost,
          "MINGW_PREFIX" => prefix,
          **(variable(env, "TMP")&.match?(/\A[ -~]*\z/) ? {} : { "TMP" => windows(File.join(root, "tmp")) }),
          **(lang ? { "LANG" => lang.include?("UTF-8") ? lang.strip : "C" } : {}),
        }
      end

      # A function that answers the folders the MSYS2 installer recorded,
      # from what +query+ answers of each uninstall key, in the current
      # user's and then the computer's registry, as <tt>reg query KEY /s</tt>
      # prints it.
      def self.installed_msys2s(query: method(:reg_query))
        lambda do
          %w[HKCU HKLM].product(UNINSTALL_KEYS).flat_map { |root, key| msys2_locations(query.call("#{root}\\#{key}")) }
        end
      end

      # The folders the MSYS2 installer recorded in +listing+, the output
      # of <tt>reg query KEY /s</tt>, that exist.
      def self.msys2_locations(listing)
        listing.split(/\r?\n\s*\r?\n/).filter_map do |entry|
          values = entry.scan(/^\s+(\S.*?) {4}REG_\w+ {4}(.*?)\r?$/).to_h
          location = values["InstallLocation"]
          location if values["DisplayName"].to_s.start_with?("MSYS2") && File.directory?(location.to_s)
        end
      end

      # What <tt>reg query</tt> prints of +key+ and the keys under it, or
      # nothing where there is no +command+.
      def self.reg_query(key, command: "reg")
        IO.popen([command, "query", key, "/s"], err: File::NULL, &:read).to_s
      rescue SystemCallError
        ""
      end

      # The folder Scoop installed MSYS2 into, if Scoop is installed as
      # +command+.
      def self.scoop(command: "scoop")
        [IO.popen([command, "prefix", "msys2"], &:read).strip]
      rescue SystemCallError
        []
      end

      # What MSYS2's <tt>locale -uU</tt> in +msys_bin+ prints, or +nil+.
      def self.locale(msys_bin)
        IO.popen([File.join(msys_bin, "locale"), "-uU"], &:read)
      rescue SystemCallError
        nil
      end

      # The value of the variable +name+ in +env+, in whatever case +env+
      # spells it, as Windows reads it (ENV.to_h gives Windows' own
      # spelling, such as Path), or +nil+.
      def self.variable(env, name)
        env.find { |key, _value| key.casecmp?(name) }&.last
      end

      # +path+ with backslashes.
      def self.windows(path)
        path.tr("/", "\\")
      end
    end
  end
end
#--
# SPDX-SnippetEnd
#++
