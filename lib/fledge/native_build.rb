# frozen_string_literal: true

require "fileutils"
require_relative "binary"
require_relative "compiled_gem"
require_relative "error"
require_relative "git_package"
require_relative "path_package"
require_relative "archive"
require_relative "native_build/bindgen"
require_relative "native_build/msys2"
require_relative "native_build/built_files"
require_relative "native_build/floors"
require_relative "native_build/runtime_ruby"
require_relative "native_build/skipped"

module Fledge
  # Compiles an app's native gems for the platform Fledge runs on, against
  # the runtime's own Ruby.
  #
  # A gem that publishes only its source, or that comes from git, has an
  # extension to compile before it can load. The compiled file must suit
  # the Ruby that loads it, which in a built app is the runtime's, not the
  # developer's: its headers, its RbConfig, its ABI. And a compiler builds
  # for the computer it runs on, so Fledge compiles a gem only for the
  # platform it runs on, as <tt>gem install</tt> does, and cross-compiles
  # no desktop gem.
  #
  # This class unpacks the runtime, which holds Ruby's headers and the
  # library mkmf links against, into the build's work folder,
  # and runs the runtime's own Ruby, with none of the developer's Ruby settings, to install each
  # gem as RubyGems installs one (Gem::Installer, with the options
  # <tt>bundle config build.NAME</tt> gives) into a gem folder of its own,
  # after the gems it depends on, which its extconf.rb may require; a git
  # gem's extensions are built in its checkout into Bundler's own
  # extensions folder, as Bundler builds them. The compiler is the
  # developer's: Xcode's command line tools on macOS (with the runtime's
  # oldest macOS as the deployment target), the C compiler on Linux, whose
  # glibc the files then need,
  # MSYS2's UCRT64 toolchain on Windows, found as RubyInstaller finds it
  # for <tt>gem install</tt>, and cargo for a Rust extension. Then it
  # returns each compiled gem as a Fledge::CompiledGem, with anything it
  # compiled that needs a newer macOS than the runtime's oldest as a
  # problem, and a newer glibc as a warning (NativeBuild::Floors).
  #
  # Use it in <tt>fledge build</tt> when a target is the platform Fledge
  # runs on.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   build = Fledge::NativeBuild.new(platform: Fledge::Platform.local, runtimes: Fledge::Runtimes.new, work: Dir.mktmpdir, log: $stderr)
  #   build.call({ redcarpet => Fledge::GemPackage.new("redcarpet-3.6.1.gem") }, build_args: {})
  #   # => {redcarpet => #<Fledge::CompiledGem ...>}
  #--
  # SPDX-SnippetEnd
  #++
  class NativeBuild
    # The environment variables of the developer's own Ruby, which must not
    # reach the runtime's Ruby: those the launcher hides from an app's boot
    # (runtime/launcher/scrub.c).
    SCRUBBED = /\A(?:RUBY|GEM_|BUNDLE_|BUNDLER_)|\A(?:GEMRC|RI_FORCE_PATH_FOR_DLL)\z/i

    # The file of NativeBuild::Bindgen, which SCRIPT begins with.
    BINDGEN = File.join(File.dirname(__FILE__), "native_build", "bindgen.rb")
    # The file of NativeBuild::Msys2, which SCRIPT holds next.
    MSYS2 = File.join(File.dirname(__FILE__), "native_build", "msys2.rb")

    # What the runtime's Ruby runs, given the path of a plan: install each
    # gem as Gem::Installer#install does, or for a git gem build its
    # extensions where Bundler keeps them (Bundler::Source::Git, whose
    # extension folder Bundler's Gem::Specification#extension_dir names
    # [scope, folder].uniq.join("-")), then write where each went. A gem
    # whose extension fails to build prints RubyGems' own message, which
    # holds the build's output, as <tt>gem install</tt> does, and no
    # backtrace, and its name goes in the result, for the error Fledge
    # raises. On Windows, it first puts MSYS2's tools on PATH as RubyInstaller's own
    # operating_system.rb does before it installs a gem with extensions
    # (NativeBuild::Msys2, which needs no RubyInstaller in the runtime).
    # It begins with NativeBuild::Bindgen, whose source BINDGEN names, and
    # tells bindgen the width of +rb_len_t+ before any gem's extension is
    # built.
    SCRIPT = File.read(BINDGEN) + File.read(MSYS2) + <<~RUBY
      require "json"
      require "rubygems/installer"
      require "rubygems/ext"
      plan = JSON.parse(File.read(ARGV.fetch(0)))
      home = plan.fetch("home")
      if Gem.win_platform?
        begin
          ENV.update(Fledge::NativeBuild::Msys2.environment(ENV.to_h, platform: RUBY_PLATFORM, ruby_bin: File.join(RbConfig::TOPDIR, "bin")))
        rescue RuntimeError => e
          warn e.message
          exit 1
        end
      end
      ENV.update(Fledge::NativeBuild::Bindgen.env(ENV.to_h, RbConfig::CONFIG.fetch("CPPFLAGS", "")))
      building = nil
      results = plan.fetch("jobs").map do |job|
        if job["gem"]
          installer = Gem::Installer.at(job.fetch("gem"), install_dir: home, bin_dir: File.join(home, "bin"), ignore_dependencies: true,
            document: [], build_args: job.fetch("build_args"), wrappers: true, env_shebang: false, force: true)
          building = installer.spec.full_name
          spec = installer.install
        else
          spec = Gem::Specification.load(job.fetch("gemspec"))
          building = spec.full_name
          spec.full_gem_path = File.dirname(job.fetch("gemspec"))
          extensions = File.join(home, "bundler", "gems", "extensions", Gem::Platform.local.to_s, Gem.extension_api_version)
          spec.extension_dir = File.join(extensions, [job.fetch("scope"), File.basename(spec.full_gem_path)].uniq.join("-"))
          Gem::Ext::Builder.new(spec, job.fetch("build_args")).build_extensions
        end
        { "gem_dir" => spec.full_gem_path, "extension_dir" => spec.extension_dir }
      rescue Gem::Ext::BuildError => e
        warn e.message
        File.write(plan.fetch("result"), JSON.generate("failed" => building))
        exit 1
      end
      File.write(plan.fetch("result"), JSON.generate(results))
    RUBY

    # What the runtime's Ruby runs to write each gem's executables, given
    # the path of a plan: for each gem, a copy of it with its extensions
    # taken out (already compiled, or compiled elsewhere, by now), packed
    # as <tt>gem build</tt> packs it and installed as <tt>gem install</tt>
    # installs it, into a gem folder and bin folder of its own, so that
    # RubyGems writes the very wrappers it writes for the runtime's own
    # gems: ones that find the ruby beside them (Gem::Installer#shebang and
    # #bash_prolog_script, for a Ruby built to be relocated, and
    # #windows_stub_script, when ruby.exe is in the folder they are written
    # to), so they go in the unpacked runtime's own bin folder
    # (Gem.default_bindir; Gem.bindir is the build's gem folder's, as
    # GEM_HOME names it). Their
    # interpreter line is the one the runtime's own wrappers have,
    # <tt>#!/usr/bin/env ruby</tt>, which <tt>ruby -x</tt> skips, so
    # that no path of this computer is in them. It packs each gem under
    # RubyGems' silent interface (Gem::SilentUI), since
    # Gem::Package#build reports what it packed through +say+
    # (<tt>rubygems/package.rb</tt>, line 314, at RubyGems 4.0.20), and
    # that report is no business of the build's log.
    STUBS = <<~RUBY
      require "fileutils"
      require "json"
      require "rubygems/installer"
      require "rubygems/package"
      def Gem.ruby = "/usr/bin/env ruby"
      plan = JSON.parse(File.read(ARGV.fetch(0)))
      results = plan.fetch("jobs").each_with_index.map do |job, index|
        if job["gem"]
          package = Gem::Package.new(job.fetch("gem"))
          dir = File.join(File.dirname(plan.fetch("home")), "stubs", index.to_s)
          package.extract_files(dir)
          spec = package.spec
        else
          dir = job.fetch("dir")
          spec = Gem::Specification.load(job.fetch("gemspec"))
        end
        spec.extensions = []
        built = Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) { Dir.chdir(dir) { File.expand_path(Gem::Package.build(spec, true)) } }
        Gem::Installer.at(built, install_dir: File.join(File.dirname(plan.fetch("home")), "stub-gems"), bin_dir: Gem.default_bindir,
          ignore_dependencies: true, document: [], wrappers: true, env_shebang: false, force: true).install
        { "executables" => spec.executables, "bin" => Gem.default_bindir }
      end
      File.write(plan.fetch("result"), JSON.generate(results))
    RUBY

    # The files RubyGems writes into an extension's folder that only a
    # person reading why a build failed needs, and which hold the build
    # machine's paths.
    LOGS = %w[gem_make.out mkmf.log].freeze

    # The platform this build compiles for, which is the one Fledge runs
    # on.
    attr_reader :platform

    # Creates the build.
    #
    # [platform] The Fledge::Platform Fledge runs on.
    # [runtimes] The Fledge::Runtimes that finds the runtime.
    # [work] The build's own folder, which the caller removes.
    # [log] Where the compiler's output goes, such as <tt>$stderr</tt>.
    # [env] The environment to start from (default: +ENV+).
    def initialize(platform:, runtimes:, work:, log:, env: ENV)
      @platform = platform
      @work = File.join(work, "native-#{platform}")
      @runtime_ruby = RuntimeRuby.new(platform:, runtimes:, work: @work, log:, env:)
    end

    # Compiles each of +packages+ (Fledge::GemPackage, Fledge::GitPackage, or
    # Fledge::PathPackage, by gem) with an extension, and returns +packages+ with each compiled
    # one as a Fledge::CompiledGem. +build_args+ holds each gem's build
    # options by its name. Raises Fledge::Error when a gem does not
    # compile, saying which; the compiler's output is in the log.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   build.call(packages, build_args: { "nokogiri" => ["--use-system-libraries"] }).values.grep(Fledge::CompiledGem).size # => 1
    #--
    # SPDX-SnippetEnd
    #++
    def call(packages, build_args:)
      wanted = packages.select { |_, package| package.extensions? }
      return packages if wanted.empty?

      jobs = install_order(packages, wanted).map { |gem| job(gem, packages.fetch(gem), build_args.fetch(gem.name, [])) }
      results = @runtime_ruby.run(jobs.map { |job| job[2] })
      compiled = {} # : Hash[locked_gem, CompiledGem]
      jobs.zip(results).each do |(gem, package, _, args), result|
        compiled[gem] = compiled_gem(gem, package, args, result.to_h) if wanted.key?(gem)
      end
      packages.to_h { |gem, package| [gem, compiled.fetch(gem, package)] }
    end

    # The executables of the gems in +packages+, as the runtime's RubyGems
    # writes them (STUBS): for each gem with executables, an Entry for each
    # program with its path relative to the runtime's bin folder, by gem.
    # +packages+ are as #call returns them, compiled or not.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   build.binstubs(packages).transform_values { |entries| entries.map(&:path) } # => {tool => ["tool-cli"]}
    #--
    # SPDX-SnippetEnd
    #++
    def binstubs(packages)
      jobs = packages.filter_map { |gem, package| stub_job(gem, package) }
      return {} if jobs.empty?

      results = @runtime_ruby.run(jobs.map { |_, job| job }, source: STUBS, message: "Writing the gems' executables for #{@platform}",
        failure: "the runtime's RubyGems could not write a gem's executables; its output is above")
      jobs.zip(results).to_h do |(gem, _), result|
        result = result.to_h
        names = Array(result.fetch("executables")).flat_map { |name| [name.to_s, "#{name}.bat"] }
        [gem, names.filter_map { |name| program(result.fetch("bin").to_s, name) }]
      end
    end

    # The plan's job that writes +package+'s executables, or +nil+ when it
    # has none.
    private def stub_job(gem, package)
      base = package.is_a?(CompiledGem) ? package.package : package
      return nil if base.spec.executables.empty?

      case base
      when GemPackage then [gem, { "gem" => base.path }]
      when GitPackage then [gem, { "dir" => File.dirname(File.join(base.checkout, base.gemspec)), "gemspec" => File.join(base.checkout, base.gemspec) }]
      when PathPackage
        copy = base.copy_listed_to(File.join(home, "..", "stub-copies", base.scope))
        [gem, { "dir" => copy, "gemspec" => File.join(copy, base.gemspec) }]
      else raise Error, "#{gem} is not a gem from a gem server, from git, or from a folder"
      end
    end

    # The program +name+ the stubs run wrote, as an Entry with the name for
    # its path, or +nil+ when it wrote none (a Windows wrapper
    # that a platform does not write).
    private def program(bin, name)
      path = File.join(bin, name)
      Entry.file(name, File.binread(path), mode: File.executable?(path) ? 0o755 : 0o644) if File.file?(path)
    end

    # The gems to install for the build, each after the gems it depends on:
    # every gem with an extension, and the gems from a gem server that any
    # of them needs, which its extconf.rb may require (rb_sys, or
    # mini_portile2). A gem with an extension also needs the development
    # dependencies the lockfile locks, which gem install --development
    # installs first and which its extconf.rb may activate (Lota's activates
    # Rice, whose headers it compiles against).
    private def install_order(packages, wanted)
      by_name = packages.keys.to_h { |gem| [gem.name, gem] }
      order = [] # : Array[locked_gem]
      seen = [] # : Array[locked_gem]
      visit = lambda do |gem|
        next if seen.include?(gem)

        seen << gem
        spec = packages.fetch(gem).spec
        needs = wanted.key?(gem) ? spec.dependencies : spec.runtime_dependencies
        needs.each { |dependency| by_name[dependency.name]&.then { |needed| visit.call(needed) } }
        order << gem
      end
      wanted.each_key { |gem| visit.call(gem) }
      order.reject { |gem| !gem.is_a?(LockedGem) && !packages.fetch(gem).extensions? }
    end

    # [gem, package, the plan's job for it, its build options].
    private def job(gem, package, args)
      case package
      when GemPackage then [gem, package, { "gem" => package.path, "build_args" => args }, args]
      when GitPackage
        checkout = File.join(home, "bundler", "gems", package.scope)
        unless File.directory?(checkout)
          FileUtils.mkdir_p(File.dirname(checkout))
          FileUtils.cp_r(package.checkout, checkout)
          FileUtils.rm_rf(File.join(checkout, ".git"))
        end
        [gem, package, { "gemspec" => File.join(checkout, package.gemspec), "scope" => package.scope, "build_args" => args }, args]
      when PathPackage
        checkout = package.copy_to(File.join(home, "bundler", "gems", package.scope))
        [gem, package, { "gemspec" => File.join(checkout, package.gemspec), "scope" => package.scope, "build_args" => args }, args]
      else raise Error, "#{gem} is neither a gem from a gem server nor one from git"
      end
    end

    # The gem folder the runtime's Ruby installs into.
    private def home
      @runtime_ruby.home
    end

    # +package+, compiled, with what its build wrote into the gem's folder
    # and its extensions folder.
    private def compiled_gem(gem, package, args, result)
      gem_dir = result.fetch("gem_dir").to_s
      extension_dir = result.fetch("extension_dir").to_s
      built = BuiltFiles.of(package, gem_dir)
      extensions = files_in(extension_dir).reject { |entry| LOGS.include?(entry.path) }
      build_info = File.join(home, "build_info", "#{package.spec.full_name}.info")
      loaded = BuiltFiles.loaded(built, package.spec.require_paths) + extensions
      CompiledGem.new(
        package:, built:, extensions:, extension_dir: relative_to_home(extension_dir), build_args: args,
        build_info: File.file?(build_info) ? File.read(build_info) : nil,
        problems: Floors.problems(gem, loaded, platform), warnings: Floors.warnings(gem, loaded, platform) + Skipped.warnings(gem.to_s, package.spec.extensions, loaded),
      )
    end

    # The entries under +folder+, with paths relative to it.
    private def files_in(folder)
      File.directory?(folder) ? Entry.walk(folder) : []
    end

    private def relative_to_home(path)
      File.expand_path(path).delete_prefix("#{File.expand_path(home)}/")
    end
  end
end
