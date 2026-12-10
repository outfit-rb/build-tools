# frozen_string_literal: true

require "fileutils"
require "open3"
require_relative "runtime_builder"

# Builds the relocatable CRuby for glibc Linux and macOS, which a
# runtime's build runs and the Unix recipe copies a runtime from, and
# which a developer can install as their Ruby. The archive holds one
# folder, ruby/VERSION/, a prefix of Ruby's own layout: bin/, include/,
# lib/ with the shared libruby and lib/ruby, and libexec/cert.pem.
#
# The Ruby is built as the musl runtimes' is (RuntimeBuilder::RubyBuild),
# from ruby-build's ruby pin and musl-ruby's library pins, with YJIT and
# ZJIT, by the Rust compiler ruby-build pins. On glibc Linux, bin/ruby
# links libxcrypt, built from its pin as a runtime builds it, from
# lib/libcrypt.so.2 beside it, and every compiled file must run on
# GLIBC_FLOOR; on macOS, on the macOS floor (Fledge::Platform).
class RubyArchive
  # The oldest glibc the archive runs on: Ubuntu 22.04's, where Lota's CI
  # installs its development Ruby. Apps' floor stays
  # Fledge::Platform::GLIBC_MINIMUM, which Fledge's own programs set.
  GLIBC_FLOOR = "2.35"

  # OpenSSL's Configure target for each platform.
  OPENSSL_TARGETS = {
    "x86_64-linux" => "linux-x86_64",
    "aarch64-linux" => "linux-aarch64",
    "arm64-darwin" => "darwin64-arm64-cc",
  }.freeze

  def initialize(platform: Fledge::Platform.local, work: File.join(RuntimeBuilder::ROOT, "tmp", "ruby-archive"),
    builder: RuntimeBuilder.new(platform:, work:)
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
  # macOS or glibc Linux runtime copies its Ruby from, as it would from
  # an unpacked archive (RuntimeBuilder::Unix).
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

  # What #ruby leaves in the build folder that a runtime copies from, as
  # paths relative to it: Ruby's prefix, #deps, #xcrypt on Linux, and the
  # source's list of bundled gems (#bundled_gems).
  def outputs
    ["ruby", "deps", *("libxcrypt-prefix" if linux?), File.join("sources", "ruby", "gems", "bundled_gems")]
  end

  # The folder #ruby builds in, which it empties first.
  def build_dir
    File.join(@work, @platform.name)
  end

  # The prefix the libraries Ruby's extensions link statically were
  # built into, with their headers, static libraries, and pkg-config
  # files, which a runtime keeps for gems to compile against
  # (RuntimeBuilder::Unix::GEM_LIBRARIES) and the archive leaves out.
  def deps
    File.join(build_dir, "deps")
  end

  # The prefix libxcrypt was built into on glibc Linux, whose library a
  # runtime's launcher links too.
  def xcrypt
    File.join(build_dir, "libxcrypt-prefix")
  end

  # Removes from +prefix+ what a runtime removes from the Ruby it copies,
  # with the code the runtimes use (RuntimeBuilder::Pruning), since no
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
    removed = RuntimeBuilder::Pruning.prune(ruby, bundled_gems)
    RuntimeBuilder::Pruning.prune_bin(File.join(prefix, "bin"), removed)
    RuntimeBuilder::Pruning.strip_extensions(@builder, ruby) if linux?
    Dir.glob(File.join(prefix, "lib", "libruby*.{so.*,dylib}")).reject { |library| File.symlink?(library) }
      .each { |library| RuntimeBuilder::Pruning.strip_libruby(@builder, library) }
  end

  # The bundled gems of the Ruby this archive is built from, as its own
  # source lists them (gems/bundled_gems), and not as runtime/sources.yml
  # lists those of the Ruby a runtime copies: the archive's Ruby may be
  # newer, and pruning by the older list would remove a gem it bundles.
  def bundled_gems
    RuntimeBuilder::Pruning.bundled_gems(File.join(build_dir, "sources", "ruby"))
  end

  # Audits +prefix+ against the license policy as the runtimes are, and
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
    LicenseAudit::SourceBundle.new(platform: @platform.name, downloads: @builder.downloads, archive: true)
  end

  def version
    pins.fetch("ruby").fetch("version")
  end

  # The pins the Ruby builds from: ruby-build's Ruby source, and the
  # libraries and certificates musl-ruby pins.
  def pins
    @builder.sources.fetch("musl-ruby").merge("ruby" => @builder.sources.fetch("ruby-build").fetch("ruby"))
  end

  # On Linux, Ruby's configure links libruby with the computer's zlib
  # wherever it finds one (AC_CHECK_LIB(z, uncompress), for addr2line.c to
  # read compressed debug sections, which pruning strips anyway), and the
  # manylinux image has one, so bin/ruby and the launcher would need
  # libz.so.1; the cached answer no keeps them to the C library, as the
  # musl runtimes' Ruby is. On Linux too, LIBS gives every extension
  # libdl: with a shared libruby an extension links only LIBS beside it,
  # and the static libcrypto that openssl.so links calls dlopen, which
  # glibc keeps in libdl before 2.34, so without it the extension's
  # configure finds no OpenSSL.
  def ruby_build(xcrypt)
    options = ["--enable-zjit", *(["ac_cv_lib_z_uncompress=no", "LIBS=-ldl"] if linux?)]
    RuntimeBuilder::RubyBuild.new(builder: @builder, build_dir:, pins:, edits: [],
      openssl_target: OPENSSL_TARGETS.fetch(@platform.name), options:, library_path: xcrypt,
      ldflags: linux? ? ["-static-libgcc", *RuntimeBuilder::Hardening::RUBY_LINK.fetch(:glibc)].join(" ") : nil,
      certificates: RuntimeBuilder::SystemCertificates,
      env: environment(xcrypt), make_options: linux? ? RuntimeBuilder::RubyBuild::Relocatable::PIE : [])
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
  def relocate(prefix, xcrypt)
    Dir.glob(File.join(prefix, "lib", "ruby", "*", "*", "rbconfig.rb")).each do |path|
      rewrite(path, xcrypt, libdir: "$(libdir)") { |text| text.gsub(prefix, "/ruby/#{version}") }
    end
    Dir.glob(File.join(prefix, "lib", "pkgconfig", "*.pc")).each do |path|
      rewrite(path, xcrypt, libdir: "${libdir}") { |text| text.sub(/^prefix=#{Regexp.escape(prefix)}$/, "prefix=${pcfiledir}/../..") }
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
    xcrypt = linux? ? RuntimeBuilder::Linux.build_libxcrypt(@builder, build_dir) : nil
    ruby_build(xcrypt).call(prefix)
    install_libcrypt(xcrypt, prefix) if xcrypt
    relocate(prefix, xcrypt)
    prefix
  end

  private def rewrite(path, xcrypt, libdir:)
    deps = Regexp.escape(self.deps)
    text = File.read(path).gsub(/ ?'--with-[\w-]+-dir=#{deps}'/, "")
    if xcrypt
      text = text.gsub("-L#{File.join(xcrypt, 'lib')}", "-L#{libdir}").gsub(/-I#{Regexp.escape(File.join(xcrypt, 'include'))} ?/, "")
    end
    File.write(path, yield(text))
  end

  # The build's environment: the pinned Rust compiler first on PATH; on
  # macOS the deployment target of the macOS floor; and on glibc Linux a
  # loader path to the libxcrypt built for it, which miniruby and the
  # Ruby that make install runs need while they run in the build folder.
  # It is the build's alone: nothing installed records it, and the
  # installed bin/ruby finds its libcrypt through $ORIGIN/../lib.
  private def environment(xcrypt)
    rust = install_rust
    env = { "PATH" => [File.join(rust, "bin"), ENV.fetch("PATH", "")].join(File::PATH_SEPARATOR) }
    env["MACOSX_DEPLOYMENT_TARGET"] = Fledge::Platform::MACOS_MINIMUM unless linux?
    env["LD_LIBRARY_PATH"] = File.join(xcrypt, "lib") if xcrypt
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
  # name the linker looks for when a gem's mkmf links -lcrypt, and has
  # bin/ruby and libruby find it there wherever the prefix is.
  private def install_libcrypt(xcrypt, prefix)
    library = Dir.glob(File.join(xcrypt, "lib", "libcrypt.so.*")).find { |path| File.basename(path).match?(/\Alibcrypt\.so\.\d+\z/) }
    raise "libxcrypt built no libcrypt.so.N" unless library

    lib = File.join(prefix, "lib")
    FileUtils.cp(File.realpath(library), File.join(lib, File.basename(library)))
    FileUtils.ln_sf(File.basename(library), File.join(lib, "libcrypt.so"))
    @builder.run("patchelf", "--force-rpath", "--set-rpath", "$ORIGIN/../lib", File.join(prefix, "bin", "ruby"))
    Dir.glob(File.join(lib, "libruby.so.*")).reject { |library| File.symlink?(library) }.each do |library|
      @builder.run("patchelf", "--force-rpath", "--set-rpath", "$ORIGIN", library)
    end
  end

  # On macOS, names libruby by its @rpath, in libruby itself and in every
  # file that links it, and gives bin/ruby the run path to lib/, so that a
  # program outside the prefix that loads libruby, and puts lib/ on its
  # own run path, loads the extensions too: Ruby's install names it by
  # @executable_path, which only bin/ruby's own folder satisfies. Each
  # changed file is signed again, ad hoc, since Apple Silicon runs only
  # signed code and the change breaks the signature the linker made.
  def use_rpath(prefix)
    library = Dir.glob(File.join(prefix, "lib", "libruby.*.dylib")).find { |path| !File.symlink?(path) } or
      raise "#{prefix}/lib holds no libruby"
    old = @builder.capture("otool", "-D", library).lines.last.to_s.strip
    new = "@rpath/#{File.basename(library)}"
    @builder.run("install_name_tool", "-id", new, library)
    ruby = File.join(prefix, "bin", "ruby")
    linking = [ruby, *Dir.glob(File.join(prefix, "lib", "ruby", "**", "*.bundle"))].select do |path|
      @builder.capture("otool", "-L", path).include?(old)
    end
    linking.each { |path| @builder.run("install_name_tool", "-change", old, new, path) }
    @builder.run("install_name_tool", "-add_rpath", "@executable_path/../lib", ruby)
    [library, *linking].uniq.each { |path| @builder.run("codesign", "--sign", "-", "--force", path) }
  end

  # Fails unless nothing Ruby reads its folders from names the build
  # folder, bin/ruby needs only the system's C library and the libraries
  # beside it in lib/, every compiled file runs on the floor, and both
  # JITs are compiled in.
  private def check(prefix)
    ruby = File.join(prefix, "bin", "ruby")
    check_relocated(prefix)
    check_floor(prefix)
    check_libraries(ruby) if linux?
    %w[yjit zjit].each do |jit|
      enabled = @builder.capture(ruby, "--#{jit}", "-e", "print RubyVM::#{jit.upcase}.enabled?")
      raise "#{ruby} --#{jit} leaves #{jit.upcase} disabled" unless enabled == "true"
    end
  end

  private def check_floor(prefix)
    files = Dir.glob(File.join(prefix, "{bin/ruby,lib/**/*.{so,bundle,dylib}}"))
    readers = Fledge::Binary::Readers.local(linux? ? "linux" : "darwin")
    late = Fledge::Binary.read(files, readers:).filter_map do |path, binary|
      found = linux? ? binary.glibc_minimum : binary.macos_minimum
      "#{path} (#{found})" if found && Gem::Version.new(found) > Gem::Version.new(floor)
    end
    raise "these need more than #{floor}: #{late.join(', ')}" unless late.empty?
  end

  private def check_libraries(ruby)
    dynamic = @builder.capture("readelf", "-d", ruby)
    raise "#{ruby} has a RUNPATH, which LD_LIBRARY_PATH overrides" if dynamic.include?("(RUNPATH)")
    raise "#{ruby} has no RPATH of $ORIGIN/../lib" unless dynamic.include?("Library rpath: [$ORIGIN/../lib]")

    foreign = dynamic.scan(/\(NEEDED\)\s+Shared library: \[([^\]]+)\]/).flatten.grep_v(RuntimeBuilder::Linux::ALLOWED)
    raise "#{ruby} needs libraries the archive does not hold: #{foreign.join(', ')}" unless foreign.empty?
  end

  private def floor
    linux? ? GLIBC_FLOOR : Fledge::Platform::MACOS_MINIMUM
  end

  private def linux?
    @platform.os == "linux"
  end
end

if $PROGRAM_NAME == __FILE__
  platform = ARGV.first ? Fledge::Platform.find(ARGV.first) : Fledge::Platform.local
  puts RubyArchive.new(platform:).call
end
