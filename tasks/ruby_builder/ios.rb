# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "tmpdir"
require_relative "mobile"
require_relative "ios_cross_build"

class RubyBuilder
  # iOS and iPadOS: Ruby for devices and for the Simulator, both arm64,
  # built with Xcode's compilers after xord/cruby's Rakefile (at 11d62c4,
  # lines 499 to 724), as a shared library with each extension a dynamic
  # library of its own, and packed with Xcode's own tools as an
  # XCFramework of two dynamic frameworks, OutfittedRuby.xcframework.
  #
  # Each slice holds OutfittedRuby.framework (Ruby's shared library,
  # under the install name <tt>@rpath/OutfittedRuby.framework/OutfittedRuby</tt>,
  # and its headers), and, as CPython's XCFramework for iOS does, the
  # Ruby the slice runs: its lib/ruby, with each of Ruby's extensions,
  # encodings, and bundled gems' extensions a dynamic library at its
  # path there, as on a desktop, linked to OutfittedRuby; LINKS, which
  # names the framework each one becomes in an app; the privacy
  # manifests of the libraries they link (PRIVACY); Ruby's headers in
  # include/, which mkmf looks for as on a desktop; and its CA
  # certificates in libexec/, which an app copies into its bundle for
  # the slice it builds. An embedder links the framework and calls
  # Ruby's own embedding API, as it would a desktop's libruby.
  class IOS < Mobile
    include IOSCrossBuild

    # The platform each slice's frameworks are for, as CFBundleSupportedPlatforms
    # names it.
    SLICE_PLATFORMS = { "ios-arm64" => "iPhoneOS", "ios-arm64-simulator" => "iPhoneSimulator" }.freeze

    # The Info.plist of the dynamic framework +name+, for +platform+, as
    # a Hash: what an app's build and the App Store read of a bundle.
    def self.info(name, version:, platform:)
      {
        "CFBundleDevelopmentRegion" => "en",
        "CFBundleExecutable" => name,
        "CFBundleIdentifier" => "#{IDENTIFIER}.#{name}",
        "CFBundleInfoDictionaryVersion" => "6.0",
        "CFBundleName" => name,
        "CFBundlePackageType" => "FMWK",
        "CFBundleShortVersionString" => version,
        "CFBundleSupportedPlatforms" => [platform],
        "CFBundleVersion" => version,
        "MinimumOSVersion" => IOS_MINIMUM,
      }
    end

    # Ruby's framework, its binary, and the install name an app finds it
    # by.
    FRAMEWORK = PACKAGE
    INSTALL_NAME = "@rpath/#{FRAMEWORK}.framework/#{FRAMEWORK}".freeze

    # The system libraries Ruby's framework links: those the static
    # library's module map had an app link (zlib, Security, and Core
    # Foundation), which the framework's own load commands now name.
    LIBRARIES = %w[-lz -framework Security -framework CoreFoundation].freeze

    # The symbols Ruby's Darwin build keeps out of libruby's exports
    # (configure.ac, lines 3674 to 3679 at 4.1.0-preview1), so that an
    # extension's Init_ function is its own.
    HIDDEN = %w[_Init_* _InitVM_* _ruby_static_id_* *_threadptr_*].freeze

    # What Ruby's framework links GMP with, whose prefix is +gmp+: its
    # library, by the name of the framework an app holds it in
    # (Gmp::INSTALL_NAME), and a run path to the folder that holds Ruby's
    # framework, so that Ruby's finds GMP's beside it whatever run path
    # the program that loads it has.
    def self.gmp_options(gmp)
      ["-L#{File.join(gmp, 'lib')}", "-lgmp", "-Wl,-rpath,@loader_path/.."]
    end

    # Where a slice holds GMP, beside where a shared Ruby's install puts
    # Ruby's library (#library_line).
    GMP = "lib/libgmp.dylib"

    # The list in each slice of its extensions, each with the name of the
    # framework it becomes in an app, and the folder of their privacy
    # manifests.
    LINKS = "outfit.links"
    PRIVACY = "privacy"

    # What begins each extension's framework's name.
    EXTENSION = "outfittedrubyext"

    # The folders under lib/ruby that Ruby requires an extension from,
    # each followed by the feature: archdir, a gem's lib/, and a gem's
    # extension folder.
    FEATURE = %r{\A(?:[^/]+/[^/]+-darwin|gems/[^/]+/gems/[^/]+/lib|gems/[^/]+/extensions/[^/]+/[^/]+/[^/]+)/(.+\.bundle)\z}

    # A library Apple asks a privacy manifest of, by a symbol that only
    # it defines, and the manifest its own source publishes, in the
    # pinned tarball inputs/sources.yml names.
    MANIFESTS = { "openssl" => ["_OPENSSL_init_crypto", "os-dep/Apple/PrivacyInfo.xcprivacy"] }.freeze

    # The name of the framework of the extension at +path+ under
    # lib/ruby: EXTENSION and its feature, slashes as dots, with any
    # character a bundle identifier does not take as a hyphen.
    def self.extension_name(path)
      feature = path[FEATURE, 1] or raise "lib/ruby/#{path} is in no folder Ruby requires an extension from"

      "#{EXTENSION}.#{feature.tr('/', '.').gsub(/[^A-Za-z0-9.-]/, '-')}"
    end

    # One framework per slice and the XCFramework of both; then each
    # slice's Ruby beside its framework, with its extensions listed.
    private def package(stage)
      frameworks = @roots.to_h { |target, root| [target, framework(target, root)] }
      xcframework = File.join(stage, "#{FRAMEWORK}.xcframework")
      @builder.run("xcodebuild", "-create-xcframework", *frameworks.values.flat_map { |folder| ["-framework", folder] },
        "-output", xcframework)
      @roots.each do |target, root|
        slice = File.join(xcframework, target.slice)
        raise "#{xcframework} has no slice #{target.slice}" unless File.directory?(slice)

        FileUtils.mkdir_p(File.join(slice, "lib"))
        FileUtils.cp_r(File.join(root, "lib", "ruby"), File.join(slice, "lib", "ruby"))
        FileUtils.cp_r(File.join(root, "include"), File.join(slice, "include"))
        copy_certificates(File.join(slice, "libexec"))
        copy_gmp(target, slice) if gmp?
        list_extensions(target, slice, [library_line(root), *("#{Gmp::FRAMEWORK}\t#{GMP}\n" if gmp?)].join)
        check_embedder(target, slice)
      end
    end

    # Fails unless a program that embeds the ruby, which names its CA
    # file with ruby_embed_ssl_cert_file, links with Xcode's compiler for
    # +target+ against the framework in +slice+, the XCFramework's slice
    # for it, with the framework's Headers on the include path, as an
    # app links it; and unless the slice's openssl extension imports the
    # variable from OutfittedRuby, which a Mach-O file records for each
    # symbol it imports, so that the extension reads the copy the app
    # set. No build runs an iOS program, so what the extension's store
    # does with the file is proven where the desktops' builds run the
    # same C (Embedder).
    def check_embedder(target, slice)
      embedder = Embedder.new(File.join(@build_dir, target.name, "embedder"))
      framework = File.join(slice, "#{FRAMEWORK}.framework")
      @builder.run(*compiler(target).split, "-I#{File.join(framework, 'Headers')}", embedder.write, "-F#{slice}", "-framework", FRAMEWORK,
        "-o", embedder.program)
      found = Dir.glob("lib/ruby/*/*-darwin/openssl.bundle", base: slice)
      raise "#{slice} holds no one openssl extension: #{found.join(', ')}" unless found.size == 1

      openssl = File.join(slice, found.first.to_s)
      return if @builder.capture("xcrun", "nm", "-m", "-u", openssl).include?("_#{Embedder::VARIABLE} (from #{FRAMEWORK})")

      raise "#{openssl} does not take #{Embedder::VARIABLE} from #{FRAMEWORK}, where an app sets it"
    end

    # The LINKS line for Ruby's library: where a shared Ruby's install
    # puts it, libdir/LIBRUBY_SO, ROOT/lib/libruby.dylib, which RbConfig
    # names and ruby/spec looks for, under FRAMEWORK, the framework an
    # app embeds it as. A link there to the framework's binary, as
    # Android's line leads to its libruby.so (RubyBuilder::Android,
    # library_line), puts the library where Ruby says, as under ruby
    # main.rb, with no loose copy in the app. Raises unless +root+'s
    # install put it there.
    private def library_line(root)
      path = "lib/lib#{SONAME}.dylib"
      raise "#{root} has no #{path}, which a shared Ruby's install puts at libdir/LIBRUBY_SO" unless File.file?(File.join(root, path))

      "#{FRAMEWORK}\t#{path}\n"
    end

    # OutfittedRuby.framework for +target+: Ruby's shared library as Ruby's
    # build links it (template/Makefile.in, lines 354 to 357 at
    # 4.1.0-preview1), from libruby's archive, which already holds
    # dmyext.o and dmyenc.o, by which Ruby loads its extensions and
    # encodings from files (line 346), with LIBRARIES, under INSTALL_NAME
    # in place of the one Ruby's build gave it, and with the symbols
    # Ruby's own Darwin build keeps out of libruby's exports (HIDDEN);
    # its headers and Info.plist. Local
    # symbols are stripped. OpenSSL, libyaml, and libffi are linked into
    # the extensions that use them, not here, and GMP, where the ruby holds
    # it, is a library of its own that this one needs (gmp_options).
    private def framework(target, root)
      folder = File.join(@build_dir, target.name, "package")
      FileUtils.rm_rf(folder)
      FileUtils.mkdir_p(folder)
      framework = File.join(folder, "#{FRAMEWORK}.framework")
      FileUtils.mkdir_p(framework)
      binary = File.join(framework, FRAMEWORK)
      @builder.run(*compiler(target).split, "-dynamiclib", "-install_name", INSTALL_NAME, "-Wl,-headerpad_max_install_names",
        *HIDDEN.map { |pattern| "-Wl,-unexported_symbol,#{pattern}" },
        *@archives.fetch(target).flat_map { |archive| ["-Wl,-force_load,#{archive}"] }, *LIBRARIES,
        *(IOS.gmp_options(gmp(target).prefix) if gmp?), "-o", binary)
      check_gmp(binary) if gmp?
      @builder.run("xcrun", "strip", "-x", binary)
      headers(root, framework)
      info(target, framework)
      framework
    end

    # Fails unless Ruby's library +binary+ needs GMP by the name of the
    # framework that holds it in an app, and imports symbols from it:
    # Ruby's configure goes on without GMP when it can't link it, and a
    # library linked with -lgmp may need GMP and call nothing in it.
    private def check_gmp(binary)
      return if needed(binary).include?(Gmp::INSTALL_NAME) && @builder.capture("xcrun", "nm", "-m", "-u", binary).include?("(from #{Gmp::FRAMEWORK})")

      raise "#{binary} imports nothing from #{Gmp::INSTALL_NAME}, so its Ruby doesn't use GMP"
    end

    # Copies GMP for +target+ into +slice+, as an app's build finds it at
    # its path in LINKS, and checks it as an extension is checked.
    private def copy_gmp(target, slice)
      file = File.join(slice, GMP)
      FileUtils.cp(gmp(target).library, file)
      check_library(file)
    end

    # The framework's Info.plist: the keys a dynamic framework's bundle
    # carries, its identifier under IDENTIFIER, the platform of +target+'s
    # slice, the iOS floor, and Ruby's version (#bundle_version).
    private def info(target, framework)
      Dir.mktmpdir("outfit-info") do |work|
        json = File.join(work, "Info.json")
        File.write(json, JSON.generate(IOS.info(FRAMEWORK, version: bundle_version, platform: SLICE_PLATFORMS.fetch(target.slice))))
        @builder.run("plutil", "-convert", "xml1", "-o", File.join(framework, "Info.plist"), json)
      end
    end

    # The bundle version of Ruby's framework: the version of the Ruby it
    # is, by its pin's numbers, such as 4.0.0 for 4.0.0-dev, as
    # CFBundleVersion takes them. Never Outfit's version, which nothing a
    # ruby holds names, so that every release whose ruby is built from
    # the same files publishes it unchanged.
    private def bundle_version
      @builder.sources.fetch("ruby").fetch("version")[/\A\d+(?:\.\d+)*/].to_s
    end

    # Each dynamic library under +slice+'s lib/ruby: made to find Ruby at
    # INSTALL_NAME, checked (#check_extension), and stripped; listed in
    # LINKS under its framework's name (IOS.extension_name), one name for
    # each file's bytes, since a bundled gem's extension is installed
    # twice; and given the privacy manifest of a library it links that
    # Apple asks one of (MANIFESTS). LINKS begins with +libraries+, the
    # line for Ruby's own library (#library_line), and GMP's.
    private def list_extensions(target, slice, libraries)
      ruby = File.join(slice, "lib", "ruby")
      libruby = @builder.capture("xcrun", "otool", "-D", shared_libruby(target)).lines.last.strip
      named = {} # : Hash[String, String]
      digests = {} # : Hash[String, String]
      lines = Dir.glob("**/*.bundle", base: ruby).sort.filter_map do |path|
        file = File.join(ruby, path)
        next unless File.file?(file) && !File.symlink?(file)

        name = IOS.extension_name(path)
        digest = Digest::SHA256.file(file).hexdigest
        raise "lib/ruby/#{named[name]} and lib/ruby/#{path} would both be #{name}" if named.key?(name) && digests[name] != digest

        named[name] ||= path
        digests[name] = digest
        @builder.run("xcrun", "install_name_tool", "-change", libruby, INSTALL_NAME, file)
        check_extension(file)
        manifest(slice, name, file)
        @builder.run("xcrun", "strip", "-x", file)
        "#{name}\tlib/ruby/#{path}\n"
      end
      File.write(File.join(slice, LINKS), [libraries, *lines].join)
    end

    # Fails unless +file+ is a library an app can hold (#check_library)
    # that exports the Init function dln.c looks it up by: Init_ and the
    # file's name up to its first dot (dln.c, lines 113 to 125 at
    # 4.1.0-preview1).
    private def check_extension(file)
      check_library(file)
      init = "_Init_#{File.basename(file)[/\A[^.]*/]}"
      exported = @builder.capture("xcrun", "nm", "-g", "-U", "-j", file).split
      raise "#{file} does not export #{init.delete_prefix('_')}, which Ruby looks it up by" unless exported.include?(init)
    end

    # The install names of the libraries the dynamic library +file+ needs:
    # what otool lists after the file's name and its own install name.
    private def needed(file)
      @builder.capture("xcrun", "otool", "-L", file).lines.drop(2).map { |line| line.strip.split.first.to_s }
    end

    # Fails unless +file+ is a dynamic library (MH_DYLIB, mach-o/loader.h)
    # that needs only Apple's libraries and Ruby's, and looks up no symbol
    # in whatever image happens to define it (-undefined dynamic_lookup).
    private def check_library(file)
      type = File.binread(file, 16).unpack("V4")
      raise "#{file} is not a 64-bit Mach-O dynamic library" unless type[0] == 0xfeedfacf && type[3] == 6

      foreign = needed(file).reject { |library| library == INSTALL_NAME || library.start_with?("/usr/lib/", "/System/Library/") }
      raise "#{file} needs libraries iOS does not provide: #{foreign.join(', ')}" unless foreign.empty?

      looked_up = @builder.capture("xcrun", "nm", "-m", "-u", file).lines.grep(/dynamically looked up/)
      raise "#{file} looks up symbols in no named library: #{looked_up.first(3).join}" unless looked_up.empty?
    end

    # Writes the manifest of each library in MANIFESTS that the extension
    # +file+ links, its symbols not yet stripped, as +slice+'s
    # PRIVACY/NAME.xcprivacy.
    private def manifest(slice, name, file)
      symbols = @builder.capture("xcrun", "nm", "-j", file).split
      MANIFESTS.each do |library, (symbol, path)|
        next unless symbols.include?(symbol)

        folder = File.join(slice, PRIVACY)
        FileUtils.mkdir_p(folder)
        source = File.join(@build_dir, "sources", "#{library}-manifest")
        FileUtils.rm_rf(source)
        FileUtils.mkdir_p(source)
        @builder.run("tar", "-xzf", @builder.fetch(pin(library).fetch("url"), pin(library).fetch("sha256")), "-C", source,
          "--strip-components=1", "*/#{path}")
        FileUtils.cp(File.join(source, path), File.join(folder, "#{name}.xcprivacy"))
      end
    end

    private def ruby_headers(root)
      RubyBuilder.ruby_headers(root)
    end

    # The Headers folder of +framework+: Ruby's headers, with its
    # configuration header beside the rest (ruby/config.h), so that one
    # folder on the include path serves #include <ruby.h>.
    private def headers(root, framework)
      headers = File.join(framework, "Headers")
      FileUtils.cp_r(ruby_headers(root), headers)
      arch = File.join(headers, "arm64-darwin")
      FileUtils.cp_r(File.join(arch, "ruby", "."), File.join(headers, "ruby"))
      FileUtils.rm_rf(arch)
      headers
    end
  end
end
