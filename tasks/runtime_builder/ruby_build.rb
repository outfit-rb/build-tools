# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "etc"
require "fileutils"
require "rbconfig"

class RuntimeBuilder
  # Builds CRuby from its pinned release-shaped tarball into a prefix of
  # its own, as rv-ruby builds its portable Rubies: a static libruby
  # that finds its library from the program that holds it, YJIT, every
  # extension a shared object, and OpenSSL, libyaml, libffi, and zlib
  # built from their pins and linked statically into the extensions that
  # use them, with Mozilla's CA certificates as libexec/cert.pem, found
  # as rv-ruby's Ruby finds them (Certificates) or as the computer's own
  # programs do (SystemCertificates). The musl recipe builds its Ruby
  # with it, and RubyArchive the Ruby of the macOS and glibc Linux
  # runtimes, which Fledge also publishes for developers. On Windows it
  # builds Ruby's DLL instead (Shared), in an MSYS2 of the build's own
  # (Msys2).
  #
  # Ruby is built in its source folder, as rv-ruby builds it
  # (Abstract/rv-ruby.rb, lines 157 to 174, at spinel-coop/rv-ruby
  # f57186e): tool/rbinstall.rb writes each default gem's specification
  # from its gemspec in the folder make runs in, and built beside its
  # source, io-nonblock's specification keeps RubyGems from activating
  # the gem for require "io/nonblock" (Mobile#build_target).
  class RubyBuild
    # How a Ruby for macOS or Linux is built: a shared libruby that finds
    # its library from the program that loads it, with YJIT, without Windows' own
    # extensions, and with the Ruby running the build as its baseruby;
    # every library is position-independent, since it goes into a
    # program or a shared object; and OpenSSL's folder is /etc/ssl, as a
    # Unix computer's own OpenSSL has it.
    module Relocatable
      # On Linux, make links bin/ruby as a position-independent executable:
      # Ruby's configure asks for PIE only when it builds no shared libruby
      # (configure.ac, "enable PIE if possible"), and EXE_LDFLAGS, which
      # defaults to LDFLAGS, is what Ruby's Makefile links its programs with,
      # and not libruby (template/Makefile.in).
      PIE = ["EXE_LDFLAGS=$(LDFLAGS) -pie"].freeze

      def self.options
        ["--enable-load-relative", "--enable-shared", "--enable-yjit", "--with-baseruby=#{RbConfig.ruby}", "--with-out-ext=win32,win32ole"]
      end

      def self.pic = ["-fPIC"]
      def self.openssl = [*pic, "--openssldir=/etc/ssl"]
      def self.openssl_make = []
    end

    # How a Ruby for Windows is built: Ruby's DLL, which the Windows
    # launcher loads when it runs, with the rest of what Ruby's configure
    # takes by default on MinGW, which builds a Ruby of its own to run the
    # build with, since the Ruby running the builder is not one MSYS2's
    # programs can run. A PE file is relocatable without -fPIC.
    #
    # OpenSSL's folders, where it reads its configuration file and looks
    # for certificates and modules, are compiled in. A MinGW build's
    # Configure takes them from the prefix, here the build's own folder,
    # and an absolute --openssldir in MSYS2's form (/etc/ssl) means a
    # folder at the root of the current drive (C:\etc\ssl): either is a
    # folder any user of the computer can make and fill with a
    # configuration file every app's OpenSSL loads (CVE-2019-1552). So
    # make sets them to C:\Program Files\Common Files\SSL, where OpenSSL's
    # own Windows builds keep them, which only an administrator can write
    # to.
    module Shared
      FOLDER = "C:/Program Files/Common Files/SSL"

      def self.options = ["--enable-shared", "--without-baseruby"]
      def self.pic = []
      def self.openssl = []
      def self.openssl_make = ["OPENSSLDIR=#{FOLDER}", "ENGINESDIR=#{FOLDER}/engines-3", "MODULESDIR=#{FOLDER}/ossl-modules"]
    end

    # +pins+ holds the pins of ruby, openssl, libyaml, libffi, zlib, and
    # ca-certificates; +series+ names the platform whose series of
    # Outfit's patches Ruby takes (Patches), or nil for none;
    # +openssl_target+ is OpenSSL's Configure target and +openssl_options+
    # the options beyond the common ones that Configure takes; +options+ are
    # configure options beyond the common ones, and +ldflags+ the LDFLAGS
    # Ruby links with, or +nil+ for none (macOS). A +library_path+ names a prefix of other libraries
    # Ruby's configure may find (libxcrypt's, on glibc Linux), and +env+
    # sets variables of every step's environment (the Rust compiler's
    # PATH, say). +certificates+ edits OpenSSL's source and Ruby's
    # openssl.rb for how the Ruby finds CA certificates: Certificates, as
    # rv-ruby's Ruby finds them, or SystemCertificates. +library+ is how
    # Ruby is built, Relocatable or Shared, and +runner+ runs each step and
    # gives each path as its programs read it: the builder itself
    # (RuntimeBuilder#run and #path), or an Msys2. +make_options+ are
    # variables make takes beside the Makefile's, when it builds and when
    # it installs.
    def initialize(builder:, build_dir:, pins:, openssl_target:, series: nil, openssl_options: [], options: [], ldflags: "-static-libgcc",
      library_path: nil, env: {}, certificates: Certificates, library: Relocatable, runner: builder, make_options: []
    )
      @builder = builder
      @build_dir = build_dir
      @pins = pins
      @series = series
      @openssl_target = openssl_target
      @openssl_options = openssl_options
      @options = options
      @ldflags = ldflags
      @library_path = library_path
      @env = env
      @certificates = certificates
      @library = library
      @runner = runner
      @make_options = make_options
    end

    # Builds the libraries and Ruby, installs Ruby into +prefix+, and
    # returns it.
    def call(prefix = File.join(@build_dir, "prefix"))
      deps = File.join(@build_dir, "deps")
      %w[zlib libyaml libffi].each { |name| build_autotools(name, deps) }
      build_openssl(deps)
      FileUtils.rm_rf(prefix)
      source = unpack(@pins.fetch("ruby"), "ruby")
      Patches.apply(source, @series, @pins.fetch("ruby").fetch("version")) if @series
      env = ruby_environment(deps)
      # Ruby's configure takes the folders as they are, in Windows' form there:
      # the extconf.rb of an extension, which a Windows miniruby runs, looks
      # for them (ext/openssl/extconf.rb, the OpenSSL library directory).
      logged("ruby-configure", "./configure", *configure_options(prefix, deps), chdir: source, env:)
      logged("ruby-make", "make", "-j#{Etc.nprocessors}", *@make_options, chdir: source, env:)
      logged("ruby-install", "make", "install-nodoc", *@make_options, chdir: source, env:)
      ca = @pins.fetch("ca-certificates")
      bundle = bundle(prefix)
      FileUtils.mkdir_p(File.dirname(bundle))
      FileUtils.cp(@builder.fetch(ca.fetch("url"), ca.fetch("sha256")), bundle)
      @certificates.edit_ruby(File.join(prefix, "lib", "ruby"))
      prefix
    end

    # Where the Ruby at +prefix+ keeps its CA bundle: where +certificates+
    # says, when it says, or else libexec/cert.pem.
    private def bundle(prefix)
      @certificates.respond_to?(:bundle) ? @certificates.bundle(prefix) : File.join(prefix, "libexec", "cert.pem")
    end

    # With Mobile::NO_GIT, the build takes the bundled gems the pinned
    # tarball carries in gems/, and downloads none.
    def configure_options(prefix, deps)
      [
        Mobile::NO_GIT,
        "--prefix=#{prefix}",
        *@library.options,
        *@options,
        "--disable-install-doc",
        "--disable-install-rdoc",
        "--with-openssl-dir=#{deps}",
        "--with-libyaml-dir=#{deps}",
        "--with-libffi-dir=#{deps}",
        "--with-zlib-dir=#{deps}",
        "--without-gmp",
        *(@library_path ? ["CPPFLAGS=-I#{File.join(@library_path, 'include')}"] : []),
        *ldflags_option,
      ]
    end

    # What Ruby's configure and make run with beyond the build's own
    # variables: PKG_CONFIG_PATH naming only the libraries built for it,
    # so that an extension whose extconf.rb asks pkg-config, as psych's
    # does for libyaml, finds those and never what the Ruby running the
    # build put there (jdx/ruby's rbconfig.rb puts its own prefix's
    # lib/pkgconfig first in PKG_CONFIG_PATH, which every program it
    # starts inherits).
    def ruby_environment(deps)
      { "PKG_CONFIG_PATH" => File.join(deps, "lib", "pkgconfig") }
    end

    # LDFLAGS for configure, or none when there is nothing to pass, as on
    # macOS, whose clang refuses -static-libgcc.
    private def ldflags_option
      flags = [*(@library_path ? ["-L#{File.join(@library_path, 'lib')}"] : []), *@ldflags].join(" ")
      flags.empty? ? [] : ["LDFLAGS=#{flags}"]
    end

    private def build_autotools(name, prefix)
      source = unpack(@pins.fetch(name), name)
      options = (name == "zlib") ? ["--static"] : ["--disable-shared", "--enable-static", "--with-pic"]
      options += %w[--disable-docs --disable-multi-os-directory] if name == "libffi"
      logged("#{name}-configure", "./configure", "--prefix=#{@runner.path(prefix)}", "--libdir=#{@runner.path(File.join(prefix, 'lib'))}",
        *options, chdir: source, env: { "CFLAGS" => ["-O2", *@library.pic].join(" ") })
      logged("#{name}-make", "make", "-j#{Etc.nprocessors}", chdir: source)
      logged("#{name}-install", "make", "install", chdir: source)
    end

    private def build_openssl(prefix)
      source = unpack(@pins.fetch("openssl"), "openssl")
      @certificates.edit_openssl(source)
      logged("openssl-configure", "./Configure", @openssl_target, "no-shared", "no-tests", "no-apps", "no-docs", "no-module",
        *@openssl_options, *@library.openssl, "--prefix=#{@runner.path(prefix)}", "--libdir=lib", chdir: source)
      logged("openssl-make", "make", "-j#{Etc.nprocessors}", "build_libs", *@library.openssl_make, chdir: source)
      logged("openssl-install", "make", "install_dev", chdir: source)
    end

    private def unpack(pin, name)
      tarball = @builder.fetch(pin.fetch("url"), pin.fetch("sha256"))
      folder = File.join(@build_dir, "sources", name)
      FileUtils.rm_rf(folder)
      FileUtils.mkdir_p(folder)
      # The build owns what it unpacks: as root of a user namespace (the
      # glibc runtimes' image, entered with bubblewrap), tar otherwise
      # keeps the archive's owners, which the namespace cannot map.
      @runner.run("tar", "-xzf", @runner.path(tarball), "-C", @runner.path(folder), "--strip-components=1", "--no-same-owner",
        chdir: folder)
      folder
    end

    private def logged(name, *command, chdir:, env: {})
      path = File.join(@build_dir, "logs", "#{name}.log")
      FileUtils.mkdir_p(File.dirname(path))
      @runner.run(@env.merge(env), *command, chdir:, out: path, err: [:child, :out])
    rescue RuntimeError
      warn File.readlines(path).last(150).join
      raise
    end
  end
end
