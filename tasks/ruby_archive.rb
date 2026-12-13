# frozen_string_literal: true

require "fileutils"
require "open3"
require_relative "ruby_builder"

# Builds the relocatable CRuby for glibc Linux and macOS, which a
# ruby's build runs and the Unix recipe copies a ruby from, and
# which a developer can install as their Ruby. The archive holds one
# folder, ruby/VERSION/, a prefix of Ruby's own layout: bin/, include/,
# lib/ with the shared libruby and lib/ruby, and libexec/cert.pem.
#
# The Ruby is built as the musl rubies' is (RubyBuilder::RubyBuild),
# from Ruby's source pin and musl-ruby's library pins, with YJIT and
# ZJIT, by the Rust compiler ruby-build pins. On glibc Linux, the Ruby
# of an opt-in ruby links libxcrypt, built from its pin as a ruby
# builds it, from lib/libcrypt.so.2 beside it, and a default ruby's
# takes Ruby's own crypt(3) (#ruby_build); every compiled file must run
# on the ruby's floor (Outfit::Platform#glibc_minimum and MACOS_MINIMUM).
class RubyArchive
  # The answers to Ruby's configure that leave it to compile its own
  # crypt(3) (#ruby_build).
  OWN_CRYPT = %w[ac_cv_lib_crypt_crypt=no ac_cv_func_crypt=no ac_cv_func_crypt_r=no].freeze

  # OpenSSL's Configure target for each platform.
  OPENSSL_TARGETS = {
    "x86_64-linux" => "linux-x86_64",
    "aarch64-linux" => "linux-aarch64",
    "arm64-darwin" => "darwin64-arm64-cc",
  }.freeze

  def initialize(platform: Outfit::Platform.local, work: File.join(RubyBuilder::ROOT, "tmp", "ruby-archive"),
    builder: RubyBuilder.new(platform:, work:)
  )
    @platform = platform
    @work = work
    @builder = builder
  end

  # Builds, prunes, checks, audits, and archives the Ruby, and returns the
  # archive's path.
  def call
    prefix = ruby
    license(prefix)
    ReleaseArchive.pack(File.dirname(prefix), File.join(@work, "ruby-#{version}-#{@platform.name}.tar.gz"), top: "ruby")
  end

  # Builds, prunes, and checks the Ruby, and returns its prefix, which a
  # macOS or glibc Linux ruby copies its Ruby from, as it would from
  # an unpacked archive (RubyBuilder::Unix).
  def ruby
    FileUtils.rm_rf(build_dir)
    prefix = build(self.prefix)
    prune(prefix)
    use_rpath(prefix) unless linux?
    check(prefix)
    prefix
  end

  # The prefix #ruby builds Ruby into, in the build folder.
  def prefix
    File.join(build_dir, "ruby", version)
  end

  # What #ruby leaves in the build folder that a ruby copies from, as
  # paths relative to it: Ruby's prefix, #deps, #xcrypt where it links
  # libxcrypt, the source's list of bundled gems (#bundled_gems), and
  # bin/ruby's own object code, which a ruby carries where the start
  # code linked into bin/ruby is under the LGPL (RubyBuilder::Linux#relink).
  def outputs
    [
      "ruby",
      "deps",
      *("libxcrypt-prefix" if xcrypt?),
      *("gmp-prefix" if gmp?),
      File.join("sources", "ruby", "gems", "bundled_gems"),
      File.join("sources", "ruby", "main.o"),
]
  end

  # The folder #ruby builds in, which it empties first.
  def build_dir
    File.join(@work, @platform.name)
  end

  # The prefix the libraries Ruby's extensions link statically were
  # built into, with their headers, static libraries, and pkg-config
  # files, which a ruby keeps for gems to compile against
  # (RubyBuilder::Unix::GEM_LIBRARIES) and the archive leaves out.
  def deps
    File.join(build_dir, "deps")
  end

  # The prefix libxcrypt was built into on glibc Linux, whose library a
  # ruby's launcher links too.
  def xcrypt
    File.join(build_dir, "libxcrypt-prefix")
  end

  # Whether the Ruby links libxcrypt: an opt-in ruby's on glibc Linux
  # does, since licensing.md allows its LGPL-2.1-or-later only in the
  # opt-in ruby.
  def xcrypt?
    linux? && @builder.opt_in?
  end

  # Whether the Ruby links GMP: an opt-in ruby's does where the license
  # map lists GMP for it (RubyBuilder::Gmp.held?).
  def gmp?
    @builder.opt_in? && RubyBuilder::Gmp.held?(@platform.name, opt_in: true)
  end

  # How GMP is built for the Ruby, into a prefix in the build folder.
  def gmp
    RubyBuilder::Gmp.new(builder: @builder, build_dir:)
  end

  # The prefixes of the shared libraries the Ruby links that its build
  # makes, beside Ruby's own: libxcrypt's and GMP's, where it links them.
  def libraries
    [*(xcrypt if xcrypt?), *(gmp.prefix if gmp?)]
  end

  # Removes from +prefix+ what a ruby removes from the Ruby it copies,
  # with the code the rubies use (RubyBuilder::Pruning), since no
  # program reads it and the license audit then need not account for it:
  # debug symbols, the static libraries and headers of gems under
  # lib/ruby, documentation, the Java sources of JRuby's nkf, and a gem
  # that Ruby's source does not bundle, with its executables. Debug
  # information goes too, from the extensions on Linux and from
  # libruby. What mkmf and a gem's compile read stays: the headers in
  # include/, libruby, Ruby's pkg-config file, and the libraries beside
  # them.
  def prune(prefix)
    ruby = File.join(prefix, "lib", "ruby")
    removed = RubyBuilder::Pruning.prune(ruby, bundled_gems)
    RubyBuilder::Pruning.prune_bin(File.join(prefix, "bin"), removed)
    RubyBuilder::Pruning.strip_extensions(@builder, ruby) if linux?
    Dir.glob(File.join(prefix, "lib", "libruby*.{so.*,dylib}")).reject { |library| File.symlink?(library) }
      .each { |library| RubyBuilder::Pruning.strip_libruby(@builder, library) }
  end

  # The bundled gems of the Ruby this archive is built from, as its own
  # source lists them (gems/bundled_gems), and not as inputs/sources.yml
  # lists those of the Ruby a ruby copies: the archive's Ruby may be
  # newer, and pruning by the older list would remove a gem it bundles.
  def bundled_gems
    RubyBuilder::Pruning.bundled_gems(File.join(build_dir, "sources", "ruby"))
  end

  # Audits +prefix+ against the license policy as the rubies are, and
  # writes into it notices/NOTICES.txt, notices/sbom.spdx.json, and the
  # source of each component whose license asks for it,
  # notices/sources/ (LicenseAudit::SourceBundle), so that the archive,
  # which a developer unpacks and conveys, carries what its licenses ask
  # for. Raises LicenseAudit::Failure when the archive breaks the policy.
  def license(prefix, bundle: source_bundle, readers: LicenseAudit.readers)
    bundle.copy_into(prefix)
    @builder.license(prefix, readers:, archive: true)
  end

  # The source bundle of the archive's LGPL library, from the build's pins
  # and download cache.
  def source_bundle
    LicenseAudit::SourceBundle.new(platform: @platform.name, downloads: @builder.downloads, archive: true, opt_in: @builder.opt_in?)
  end

  def version
    pins.fetch("ruby").fetch("version")
  end

  # The pins the Ruby builds from: Ruby's source, and the libraries and
  # certificates musl-ruby pins.
  def pins
    @builder.sources.fetch("musl-ruby").merge("ruby" => @builder.sources.fetch("ruby"))
  end

  # On Linux, Ruby's configure links libruby with the computer's zlib
  # wherever it finds one (AC_CHECK_LIB(z, uncompress), for addr2line.c to
  # read compressed debug sections, which pruning strips anyway), and the
  # manylinux image has one, so bin/ruby and the launcher would need
  # libz.so.1; the cached answer no keeps them to the C library, as the
  # musl rubies' Ruby is. Without libxcrypt (#xcrypt?), the cached answers that
  # neither libcrypt nor the C library has crypt or crypt_r have Ruby
  # compile its own crypt(3), missing/crypt.c, as it does on Windows,
  # whatever libcrypt the image has, which a computer running the ruby
  # may lack. On Linux too, LIBS gives every extension
  # libdl: with a shared libruby an extension links only LIBS beside it,
  # and the static libcrypto that openssl.so links calls dlopen, which
  # glibc keeps in libdl before 2.34, so without it the extension's
  # configure finds no OpenSSL.
  # +libraries+ are the prefixes of the libraries the Ruby links that the
  # build made (#libraries).
  def ruby_build(libraries)
    options = ["--enable-zjit", *(["ac_cv_lib_z_uncompress=no", "LIBS=-ldl"] if linux?), *(OWN_CRYPT if linux? && !xcrypt?)]
    RubyBuilder::RubyBuild.new(builder: @builder, build_dir:, pins:, series: @platform.name,
      openssl_target: OPENSSL_TARGETS.fetch(@platform.name), options:, library_paths: libraries, gmp: gmp?,
      ldflags: linux? ? ["-static-libgcc", *RubyBuilder::Hardening::RUBY_LINK.fetch(:glibc)].join(" ") : nil,
      env: environment(libraries), make_options: linux? ? RubyBuilder::RubyBuild::Relocatable::PIE : [])
  end

  # Rewrites what Ruby's install recorded of the build folder, in
  # rbconfig.rb and Ruby's pkg-config file, so that mkmf, pkg-config, and
  # what reads either (CMake, rb-sys) find Ruby's headers and libraries
  # wherever the archive is unpacked. With --enable-load-relative,
  # rbconfig.rb already finds its prefix from its own folder. It still
  # records the libxcrypt folder Ruby linked from, which becomes the
  # prefix's lib/, where the library now is, and that library's headers'
  # folder, which no installed header needs; the folder of the libraries
  # linked statically into the extensions, which nothing outside the
  # build has; and the prefix itself, in configure_args and in the
  # fallback for an rbconfig.rb loaded from elsewhere, which becomes the
  # folder's name in the archive, /ruby/VERSION. The pkg-config file's
  # prefix becomes its own folder's, by pkg-config's pcfiledir.
  # +libraries+ are the prefixes of the libraries Ruby linked (#libraries).
  def relocate(prefix, libraries)
    Dir.glob(File.join(prefix, "lib", "ruby", "*", "*", "rbconfig.rb")).each do |path|
      rewrite(path, libraries, libdir: "$(libdir)") { |text| text.gsub(prefix, "/ruby/#{version}") }
    end
    Dir.glob(File.join(prefix, "lib", "pkgconfig", "*.pc")).each do |path|
      rewrite(path, libraries, libdir: "${libdir}") { |text| text.sub(/^prefix=#{Regexp.escape(prefix)}$/, "prefix=${pcfiledir}/../..") }
    end
  end

  # Fails when rbconfig.rb, a pkg-config file, or a header still names a
  # folder of the build, naming each such file and its first such line.
  def check_relocated(prefix)
    named = Dir.glob(File.join(prefix, "{lib/ruby/*/*/rbconfig.rb,lib/pkgconfig/*.pc,include/**/*.h}")).filter_map do |path|
      line = File.foreach(path).find { |text| text.include?(@work) }
      "#{path}: #{line.strip}" if line
    end
    raise "these name the build folder #{@work}:\n#{named.join("\n")}" unless named.empty?
  end

  private def build(prefix)
    RubyBuilder::Linux.build_libxcrypt(@builder, build_dir) if xcrypt?
    gmp.build if gmp?
    ruby_build(libraries).call(prefix)
    install_libcrypt(xcrypt, prefix) if xcrypt?
    gmp.install(prefix) if gmp?
    set_rpaths(prefix) if linux?
    relocate(prefix, libraries)
    prefix
  end

  private def rewrite(path, libraries, libdir:)
    deps = Regexp.escape(self.deps)
    text = File.read(path).gsub(/ ?'--with-[\w-]+-dir=#{deps}'/, "")
    libraries.each do |library|
      text = text.gsub("-L#{File.join(library, 'lib')}", "-L#{libdir}").gsub(/-I#{Regexp.escape(File.join(library, 'include'))} ?/, "")
    end
    File.write(path, yield(text))
  end

  # The build's environment: the pinned Rust compiler first on PATH; on
  # macOS the deployment target of the macOS floor; and on glibc Linux a
  # loader path to the +libraries+ built for it, which miniruby and the
  # Ruby that make install runs need while they run in the build folder.
  # It is the build's alone: nothing installed records it, and the
  # installed bin/ruby finds them through $ORIGIN/../lib.
  private def environment(libraries)
    rust = install_rust
    env = { "PATH" => [File.join(rust, "bin"), ENV.fetch("PATH", "")].join(File::PATH_SEPARATOR) }
    env["MACOSX_DEPLOYMENT_TARGET"] = Outfit::Platform::MACOS_MINIMUM unless linux?
    env["LD_LIBRARY_PATH"] = libraries.map { |library| File.join(library, "lib") }.join(File::PATH_SEPARATOR) unless libraries.empty?
    env
  end

  # Installs rustc and the Rust standard library, each from its pin,
  # with the installer each tarball carries.
  private def install_rust
    rust = File.join(build_dir, "rust")
    @builder.sources.fetch("ruby-build").fetch("rust").fetch("platforms").fetch(@platform.name).each do |name, pin|
      source = File.join(build_dir, "sources", name)
      FileUtils.mkdir_p(source)
      @builder.run("tar", "-xJf", @builder.fetch(pin.fetch("url"), pin.fetch("sha256")), "-C", source, "--strip-components=1",
        "--no-same-owner")
      @builder.run("sh", "install.sh", "--prefix=#{rust}", "--disable-ldconfig", chdir: source)
    end
    rust
  end

  # Puts the libcrypt libruby links into the prefix's lib/, with the
  # name the linker looks for when a gem's mkmf links -lcrypt.
  private def install_libcrypt(xcrypt, prefix)
    library = Dir.glob(File.join(xcrypt, "lib", "libcrypt.so.*")).find { |path| File.basename(path).match?(/\Alibcrypt\.so\.\d+\z/) }
    raise "libxcrypt built no libcrypt.so.N" unless library

    lib = File.join(prefix, "lib")
    FileUtils.cp(File.realpath(library), File.join(lib, File.basename(library)))
    FileUtils.ln_sf(File.basename(library), File.join(lib, "libcrypt.so"))
  end

  # On glibc Linux, has bin/ruby find libruby in the prefix's lib/, and
  # where the Ruby links libraries its build made (#libraries), libruby
  # those beside it, wherever the prefix is, by an RPATH: Ruby's install
  # leaves bin/ruby a RUNPATH, which LD_LIBRARY_PATH overrides, so that
  # another libruby on a person's LD_LIBRARY_PATH would load in its place
  # (#check_libraries).
  def set_rpaths(prefix)
    @builder.run("patchelf", "--force-rpath", "--set-rpath", "$ORIGIN/../lib", File.join(prefix, "bin", "ruby"))
    return if libraries.empty?

    Dir.glob(File.join(prefix, "lib", "libruby.so.*")).reject { |library| File.symlink?(library) }.each do |library|
      @builder.run("patchelf", "--force-rpath", "--set-rpath", "$ORIGIN", library)
    end
  end

  # On macOS, names libruby by its @rpath, in libruby itself and in every
  # file that links it, and gives bin/ruby the run path to lib/, so that a
  # program outside the prefix that loads libruby, and puts lib/ on its
  # own run path, loads the extensions too: Ruby's install names it by
  # @executable_path, which only bin/ruby's own folder satisfies. GMP,
  # where the Ruby links it, is named by its @rpath the same way, in place
  # of the folder of the build it was installed into, and libruby gets the
  # run path to its own folder, which holds GMP, so that it loads GMP
  # whatever run path the program has. Each changed file is signed again,
  # ad hoc, since Apple Silicon runs only signed code and the change
  # breaks the signature the linker made.
  def use_rpath(prefix)
    lib = File.join(prefix, "lib")
    library = dylib(lib, "libruby") or raise "#{lib} holds no libruby"
    libraries = [library, *dylib(lib, "libgmp")]
    ruby = File.join(prefix, "bin", "ruby")
    files = [ruby, *libraries, *Dir.glob(File.join(lib, "ruby", "**", "*.bundle"))]
    changed = libraries.flat_map { |each| [each, *name_by_rpath(each, files)] }
    @builder.run("install_name_tool", "-add_rpath", "@executable_path/../lib", ruby)
    @builder.run("install_name_tool", "-add_rpath", "@loader_path", library) if libraries.size > 1
    [*changed, ruby].uniq.each { |path| @builder.run("codesign", "--sign", "-", "--force", path) }
  end

  # The dylib named +name+ in the folder +lib+, not a link to it, or nil.
  private def dylib(lib, name)
    Dir.glob(File.join(lib, "#{name}.*.dylib")).find { |path| !File.symlink?(path) }
  end

  # Names +library+ by its @rpath, in itself and in each of +files+ that
  # links it by its old name, and returns those files.
  private def name_by_rpath(library, files)
    old = @builder.capture("otool", "-D", library).lines.last.to_s.strip
    new = "@rpath/#{File.basename(library)}"
    @builder.run("install_name_tool", "-id", new, library)
    linking = (files - [library]).select { |path| @builder.capture("otool", "-L", path).include?(old) }
    linking.each { |path| @builder.run("install_name_tool", "-change", old, new, path) }
    linking
  end

  # Fails unless nothing Ruby reads its folders from names the build
  # folder, bin/ruby needs only the system's C library and the libraries
  # beside it in lib/, every compiled file runs on the floor, both JITs
  # are compiled in, and Ruby uses GMP where it links it (#check_gmp).
  private def check(prefix)
    ruby = File.join(prefix, "bin", "ruby")
    check_relocated(prefix)
    check_floor(prefix)
    check_libraries(ruby) if linux?
    %w[yjit zjit].each do |jit|
      enabled = @builder.capture(ruby, "--#{jit}", "-e", "print RubyVM::#{jit.upcase}.enabled?")
      raise "#{ruby} --#{jit} leaves #{jit.upcase} disabled" unless enabled == "true"
    end
    check_gmp(ruby)
  end

  # Fails unless the Ruby at +ruby+ (its bin/ruby) uses GMP where the
  # build linked it, and only there (RubyBuilder::Gmp.check).
  def check_gmp(ruby)
    RubyBuilder::Gmp.check(@builder, ruby, held: gmp?)
  end

  private def check_floor(prefix)
    files = Dir.glob(File.join(prefix, "{bin/ruby,lib/**/*.{so,bundle,dylib}}"))
    readers = Outfit::Binary::Readers.local(linux? ? "linux" : "darwin")
    late = Outfit::Binary.read(files, readers:).filter_map do |path, binary|
      found = linux? ? binary.glibc_minimum : binary.macos_minimum
      "#{path} (#{found})" if found && Gem::Version.new(found) > Gem::Version.new(floor)
    end
    raise "these need more than #{floor}: #{late.join(', ')}" unless late.empty?
  end

  private def check_libraries(ruby)
    dynamic = @builder.capture("readelf", "-d", ruby)
    raise "#{ruby} has a RUNPATH, which LD_LIBRARY_PATH overrides" if dynamic.include?("(RUNPATH)")
    raise "#{ruby} has no RPATH of $ORIGIN/../lib" unless dynamic.include?("Library rpath: [$ORIGIN/../lib]")

    foreign = dynamic.scan(/\(NEEDED\)\s+Shared library: \[([^\]]+)\]/).flatten.grep_v(RubyBuilder::Linux::ALLOWED)
    raise "#{ruby} needs libraries the archive does not hold: #{foreign.join(', ')}" unless foreign.empty?
  end

  private def floor
    linux? ? @platform.glibc_minimum(opt_in: @builder.opt_in?) : Outfit::Platform::MACOS_MINIMUM
  end

  private def linux?
    @platform.os == "linux"
  end
end

if $PROGRAM_NAME == __FILE__
  platform = ARGV.first ? Outfit::Platform.find(ARGV.first) : Outfit::Platform.local
  puts RubyArchive.new(platform:).call
end
