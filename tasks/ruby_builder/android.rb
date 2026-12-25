# frozen_string_literal: true

require "digest"
require "fileutils"
require_relative "mobile"

class RubyBuilder
  # Android: Ruby for arm64-v8a and x86_64 phones and emulators, built
  # with the NDK's compilers after Termux's configure settings
  # (termux-packages, packages/ruby/build.sh; CONFIGURE) as a shared
  # library, libruby.so, as a desktop Linux ruby is, with Ruby's
  # own main.c linked against it as the ruby program (#program), and each
  # of Ruby's extensions, encodings, and bundled gems' extensions a file
  # of its own beside it (#extension_files), all packed in an AAR,
  # OutfittedRuby.aar, as native libraries for each ABI.
  #
  # Beside the AAR the ruby holds the Ruby both ABIs run: one lib/ruby
  # (Ruby names each ABI's folder for its own platform, so both fit in
  # one tree), the CA certificates in libexec/, and the headers in
  # include/ that native code linking libruby.so compiles against. An
  # embedder puts lib/ and libexec/ where the app's Ruby finds them,
  # and calls Ruby's own embedding API, as it would a desktop's libruby.
  class Android < Mobile
    # What configure is told about bionic that it cannot find out by
    # compiling. Android's seccomp filter for apps stops a process with
    # SIGSYS when it calls setgid, setuid, setregid, setreuid, setresgid,
    # or setgroups, and lets it call setresuid (bionic,
    # libc/SECCOMP_BLOCKLIST_APP.TXT, lines 9 to 30 at 731631f), and
    # bionic's setegid calls setresgid (libc/bionic/setegid.cpp), its
    # initgroups setgroups (libc/bionic/grp_pwd.cpp, lines 624 to 626),
    # and its seteuid setresuid, which the filter allows. configure finds
    # each in bionic, as on Linux, and Ruby's process.c calls its own in
    # their place, which answer as Linux does for a process without the
    # capabilities to change its IDs, without the calls the filter stops
    # (process-android-unprivileged-ids.patch). Termux, whose settings Outfit's Android
    # build follows, tells configure that setgroups, setreuid, and
    # setresuid are missing "to fix compilation on android"
    # (termux-packages, packages/ruby/build.sh, line 19 at 750b3fc), not
    # for the filter; Outfit's build compiles with them. Without
    # libcrypt, as for Termux, String#crypt raises NotImplementedError,
    # except in the previews of Ruby 4.1, which compile a crypt(3) of
    # their own, and rb_cv_type_deprecated is Termux's fix for clang.
    CONFIGURE = %w[
      ac_cv_lib_crypt_crypt=no
      rb_cv_type_deprecated=x
    ].freeze

    # The libraries Android itself provides that libruby.so and
    # Ruby's extensions may need.
    SYSTEM = /\A(?:libc|libm|libdl|liblog|libz)\.so\z/

    # What begins the name in the AAR of each of Ruby's own extension
    # files: liboutfittedrubyext.PATH.so, PATH its path under lib/ruby
    # with its slashes as dots (#extension_files).
    EXTENSION = "liboutfittedrubyext"

    # The file at the ruby's top that lists, for each ABI, each native
    # library in the AAR that belongs at a path under the app's Ruby, and
    # that path: Ruby's library, and each of its extension files.
    LINKS = "outfit.links"

    # Ruby's shared library, as Ruby's build names it (SONAME;
    # configure-android-unversioned-libruby.patch).
    LIBRARY = "lib#{SONAME}.so"

    # The AAR's one required entry (Android's "Anatomy of an AAR file"),
    # which names the package its native libraries belong to. Its
    # minSdkVersion makes the build of an app with a lower one fail, where
    # the app would be installed on an Android the libraries don't run on.
    MANIFEST = <<~XML
      <?xml version="1.0" encoding="utf-8"?>
      <manifest xmlns:android="http://schemas.android.com/apk/res/android" package="#{IDENTIFIER}">
        <uses-sdk android:minSdkVersion="#{ANDROID_API}" />
      </manifest>
    XML

    # Play requires every native library of a 64-bit app to load on
    # devices with 16 KB pages from 2027-02-01; NDK r28 and later align
    # every LOAD segment so by default, and the link says so anyway.
    PAGE = 16_384

    # The ruby's `ruby` program in each ABI's folder of native
    # libraries, named as the package installer extracts only lib*.so.
    # An app runs it through bin/ruby under the app's Ruby, a link to it.
    # No lib/ruby sits beside libruby.so in the folder of native libraries,
    # so Ruby takes its prefix from the path the program was started by,
    # such as that link (outfit-rb/patches' ruby-executed-path-prefix.patch).
    PROGRAM = "librubyexe.so"

    # Ruby's JITs for +target+, with the NDK's tools in +tools+: YJIT and
    # ZJIT, as a desktop Ruby has them, each off until the app enables
    # it (item 3 of the phone parity audit). Android lets an app
    # write code and run it ("WebView and other application-specific JIT
    # compilers", AOSP system/sepolicy, private/app.te, lines 188 and 189
    # at 4571ddd), and both JITs read the page size, 4 KB or 16 KB, from
    # sysconf (jit.c, rb_jit_get_page_size, and zjit/src/virtualmem.rs,
    # at 4.1.0-preview1). configure.ac (lines 3894 to 3910) builds no JIT
    # by itself when cross-compiling, "we can't easily cross-compile
    # with rustc", which --enable-yjit and --enable-zjit override. With
    # both, Ruby compiles them with rustc alone, as three rlibs and a
    # static library that links them (configure.ac, the release build of
    # YJIT+ZJIT; defs/jit.mk), and rustc_flags, which configure adds to
    # every rustc it runs, names Rust's own name for the target, the
    # same as the NDK's; mise.toml's Rust adds both targets' standard
    # libraries. libruby holds the JITs as one object that $(LD) -r makes
    # and $(OBJCOPY) leaves only rb_* global in (defs/jit.mk,
    # RUST_LIBOBJ); configure would find neither tool for the NDK's
    # clang, and take the build machine's, so both are the NDK's.
    def self.jit_options(target, tools)
      [
        *JITS,
        "rustc_flags=--target=#{target.triple}",
        "LD=#{File.join(tools, 'ld.lld')}",
        "OBJCOPY=#{File.join(tools, 'llvm-objcopy')}",
      ]
    end

    private def jit_options(target)
      Android.jit_options(target, tools)
    end

    # The JITs Android's Ruby has, YJIT and ZJIT, as configure is told
    # them for each target and for the build machine's miniruby
    # (Mobile#jits).
    JITS = %w[--enable-yjit --enable-zjit].freeze

    private def jits
      JITS
    end

    private def host_triple(target)
      target.triple
    end

    # The NDK, unpacked from its pinned download into the build folder,
    # and checked to be the revision inputs/sources.yml names.
    private def ndk
      @ndk ||= begin
        ndk = pin("ndk")
        host = ndk.fetch("hosts").fetch(@builder.host.name)
        zip = @builder.fetch(host.fetch("url"), host.fetch("sha256"))
        tools = File.join(@build_dir, "tools")
        root = File.join(tools, "android-ndk-#{ndk.fetch('version')}")
        @builder.run("unzip", "-q", "-o", zip, "-d", tools) unless File.file?(File.join(root, "source.properties"))
        revision = File.read(File.join(root, "source.properties"))[/^Pkg\.Revision = (\S+)/, 1]
        raise "#{root} is NDK #{revision}, not #{ndk.fetch('revision')}" unless revision == ndk.fetch("revision")

        root
      end
    end

    # The NDK's own LLVM tools, which read the Android ruby's every
    # file for the license audit.
    def readers
      Outfit::Binary::Readers.llvm(tools)
    end

    private def tools
      prebuilt = Dir.glob(File.join(ndk, "toolchains", "llvm", "prebuilt", "*")).first or raise "#{ndk} has no LLVM toolchain"
      File.join(prebuilt, "bin")
    end

    # The NDK's C compiler for +target+, for the oldest Android the ruby
    # runs on (ANDROID_API): the one Ruby is built with, and that an app's
    # native code which links the ruby compiles with.
    def compiler(target)
      environment(target).fetch("CC")
    end

    private def environment(target)
      {
        "CC" => File.join(tools, "#{target.triple}#{ANDROID_API}-clang"),
        "CXX" => File.join(tools, "#{target.triple}#{ANDROID_API}-clang++"),
        "AR" => File.join(tools, "llvm-ar"),
        "RANLIB" => File.join(tools, "llvm-ranlib"),
        "CFLAGS" => "-O2 -fPIC",
      }
    end

    # OpenSSL's own Android targets find the NDK's clang on PATH.
    private def openssl_environment(_target)
      { "ANDROID_NDK_ROOT" => ndk, "PATH" => [tools, ENV.fetch("PATH", "")].join(File::PATH_SEPARATOR) }
    end

    private def openssl_options(_target)
      ["-D__ANDROID_API__=#{ANDROID_API}"]
    end

    private def target_options(_target, deps)
      [
        *CONFIGURE,
        "--with-libffi-dir=#{deps.fetch(:libffi)}",
        "CFLAGS=-O2 -fPIC -fno-strict-aliasing",
        "CPPFLAGS=#{search_options(deps, '-I', 'include')}",
        "LDFLAGS=#{search_options(deps, '-L', 'lib')} -Wl,-z,max-page-size=#{PAGE}",
      ]
    end

    # What make is told so that it links libruby.so with a RUNPATH of its
    # own folder, where the package installer puts GMP beside it. bionic
    # looks for a library that another needs along the needing library's
    # RUNPATH, never along the program's (linker.cpp, open_library), and
    # looks in the app's folder of native libraries only in the app's
    # process, not in a program that the app starts. Ruby's Makefile takes SOLIBS, which configure.ac
    # sets to $(MAINLIBS), in its link of libruby alone, where LDFLAGS
    # would give every extension the RUNPATH too.
    FINDS_BESIDE = "SOLIBS=$(MAINLIBS) -Wl,-rpath,'$$ORIGIN'"

    private def make_variables
      [*super, *(FINDS_BESIDE if gmp?)]
    end

    # GMP builds with the NDK's tools, found on PATH.
    private def gmp_environment
      { "PATH" => [tools, ENV.fetch("PATH", "")].join(File::PATH_SEPARATOR) }
    end

    private def package(stage)
      libraries = @roots.to_h { |target, root| [target, link(target, root)] }
      links = @roots.flat_map do |target, root|
        files, lines = extension_files(target, root)
        check_embedder(target, root, libraries.fetch(target).first, files)
        libraries.fetch(target).concat(files)
        [library_line(target), *lines]
      end
      File.write(File.join(stage, LINKS), links.join)
      merge_trees(stage)
      copy_certificates(File.join(stage, "libexec"))
      pack_aar(libraries, File.join(stage, "#{PACKAGE}.aar"))
    end

    # libruby.so for +target+, as Ruby's build linked and installed it,
    # stripped and checked, the ruby program linked against it (#program),
    # and GMP, where the ruby holds it (#gmp_library). Ruby's own link of it already makes local the symbols its
    # build keeps out of its exports, and LDFLAGS aligned it for 16 KB
    # pages (#target_options). OpenSSL, libyaml, and libffi are linked into
    # the extensions that use them, not here.
    private def link(target, root)
      folder = File.join(@build_dir, target.name, "package")
      FileUtils.rm_rf(folder)
      FileUtils.mkdir_p(folder)
      library = File.join(folder, LIBRARY)
      FileUtils.cp(File.join(root, "lib", LIBRARY), library)
      FileUtils.chmod("u+w", library)
      @builder.run(File.join(tools, "llvm-strip"), "--strip-unneeded", library)
      check(library, also: (Gmp::ANDROID_LIBRARY if gmp?))
      [library, program(target, folder), *(gmp_library(target, library) if gmp?)]
    end

    # GMP for +target+, checked, beside +library+, libruby.so, in the
    # folder of its ABI's native libraries. Fails unless +library+ needs it,
    # which it doesn't where Ruby's configure couldn't link it and went on
    # without, and finds it beside itself.
    private def gmp_library(target, library)
      raise "#{library} doesn't need #{Gmp::ANDROID_LIBRARY}, so its Ruby doesn't use GMP" unless needed(library).include?(Gmp::ANDROID_LIBRARY)

      check_finds_beside(library, Gmp::ANDROID_LIBRARY)
      copy = File.join(File.dirname(library), Gmp::ANDROID_LIBRARY)
      FileUtils.cp(gmp(target).library, copy)
      check(copy)
      copy
    end

    # Fails unless a program that embeds the ruby for +target+, which names
    # its CA file with ruby_embed_ssl_cert_file, links with the NDK's
    # compiler against Ruby's headers in +root+ and +library+, libruby.so,
    # as an app's native code links it, and unless Ruby's openssl
    # extension among +extensions+ needs libruby.so and imports the
    # variable, which bionic then binds to libruby.so's, the one the app
    # set. No build runs an Android program, so what the extension's store
    # does with the file is proven where the desktops' builds run the same
    # C (Embedder).
    def check_embedder(target, root, library, extensions)
      embedder = Embedder.new(File.join(@build_dir, target.name, "embedder"))
      @builder.run(compiler(target), "-fPIE", "-pie", *Embedder.include_options(root), embedder.write,
        "-L#{File.dirname(library)}", "-l#{SONAME}", "-o", embedder.program)
      openssl = extensions.find { |path| path.end_with?(".openssl.so") } or raise "the Android ruby for #{target.name} has no openssl extension"
      imported = @builder.capture(File.join(tools, "llvm-nm"), "-D", "--undefined-only", openssl).split
      return if imported.include?(Embedder::VARIABLE) && needed(openssl).include?(LIBRARY)

      raise "#{openssl} does not take #{Embedder::VARIABLE} from #{LIBRARY}, where an app sets it"
    end

    # The LINKS line for +target+ from where Ruby's install puts a shared
    # Ruby's library, libdir/LIBRUBY_SO, ROOT/lib/libruby.so, to
    # the library in the AAR, which the package installer extracts into a
    # folder of its own: ruby/spec and a program that links Ruby look for
    # it there, as under ruby main.rb. Ruby's install puts nothing else
    # beside it, since its SONAME is that name and it has no alias
    # (configure-android-unversioned-libruby.patch).
    private def library_line(target)
      "#{target.abi}\t#{LIBRARY}\tlib/#{LIBRARY}\n"
    end

    # Each ELF file Ruby installed under +root+'s lib/ruby for +target+:
    # its extensions, encodings and transcoders, and its bundled gems'
    # extensions, in each gem's require path and in its extension folder,
    # as on a desktop. The package installer extracts only lib*.so
    # files, into a folder of its own, so each is copied, stripped, and
    # checked as libruby.so is, into the AAR's folder for the ABI
    # as EXTENSION.PATH.so, and taken out of the tree, which then holds
    # the same files for both ABIs. Returns the copies, one for each
    # file's bytes, and a LINKS line for each path.
    private def extension_files(target, root)
      ruby = File.join(root, "lib", "ruby")
      folder = File.join(@build_dir, target.name, "extensions")
      FileUtils.rm_rf(folder)
      FileUtils.mkdir_p(folder)
      named = {} # : Hash[String, String]
      digests = {} # : Hash[String, String]
      lines = Dir.glob("**/*.so", base: ruby).sort.filter_map do |path|
        from = File.join(ruby, path)
        next unless File.file?(from) && File.binread(from, 4) == "\x7FELF".b

        name = digests[Digest::SHA256.file(from).hexdigest] ||= extension_file(from, path, folder, named)
        FileUtils.rm(from)
        "#{target.abi}\t#{name}\tlib/ruby/#{path}\n"
      end
      [named.keys.map { |name| File.join(folder, name) }, lines]
    end

    # Copies the extension file +from+, at +path+ under lib/ruby, into
    # +folder+ under its name in the AAR, stripped and checked, and
    # returns the name. Raises when another file in +named+ has that name.
    private def extension_file(from, path, folder, named)
      name = "#{EXTENSION}.#{path.tr('/', '.')}"
      raise "lib/ruby/#{named[name]} and lib/ruby/#{path} would both be #{name}" if named.key?(name)

      named[name] = path
      copy = File.join(folder, name)
      FileUtils.cp(from, copy)
      @builder.run(File.join(tools, "llvm-strip"), "--strip-unneeded", copy)
      check(copy, also: LIBRARY)
      name
    end

    # The ruby program for one ABI, PROGRAM: Ruby's own main.c, as Ruby's
    # build compiled it for +target+, linked as a position-independent
    # executable against libruby.so, which it finds beside itself, where
    # the package installer extracts both, through its run path ($ORIGIN,
    # which bionic expands), so that it carries no second copy of Ruby.
    private def program(target, folder)
      executable = File.join(folder, PROGRAM)
      @builder.run(compiler(target), "-fPIE", "-pie", File.join(ruby_build(target), "main.o"), "-L#{folder}",
        "-l#{SONAME}", "-Wl,-rpath,$ORIGIN", "-Wl,-z,max-page-size=#{PAGE}", "-o", executable)
      @builder.run(File.join(tools, "llvm-strip"), "--strip-unneeded", executable)
      check(executable, also: LIBRARY)
      check_finds_beside(executable, LIBRARY)
      executable
    end

    # Fails unless +file+ looks for +library+, which it needs, in its own
    # folder.
    private def check_finds_beside(file, library)
      runpath = @builder.capture(File.join(tools, "llvm-readelf"), "-dW", file)[/\(RUNPATH\)\s+Library runpath: \[([^\]]*)\]/, 1]
      raise "#{file} does not look for #{library} beside itself: its run path is #{runpath.inspect}" unless runpath == "$ORIGIN"
    end

    # The names of the shared libraries that +file+ needs.
    private def needed(file)
      @builder.capture(File.join(tools, "llvm-readelf"), "-dW", file).scan(/\(NEEDED\)\s+Shared library: \[([^\]]+)\]/).flatten
    end

    # Fails unless +library+ needs only Android's own libraries and +also+,
    # and every LOAD segment of it is aligned for 16 KB pages.
    private def check(library, also: nil)
      foreign = needed(library).grep_v(SYSTEM) - [also]
      raise "#{library} needs libraries Android does not provide: #{foreign.join(', ')}" unless foreign.empty?

      alignments = @builder.capture(File.join(tools, "llvm-readelf"), "-lW", library).lines.grep(/\A\s*LOAD\s/).map { |line| Integer(line.split.last) }
      raise "#{library} has a LOAD segment aligned to less than #{PAGE} bytes: #{alignments}" if alignments.empty? || alignments.min < PAGE
    end

    # Both ABIs' lib/ruby, include/, and bin/ in one tree: Ruby keeps
    # each ABI's files in a folder named for its platform, and every
    # other file must be the same for both. bin/ holds the wrappers
    # RubyGems wrote for the gems' commands, as a desktop ruby's does,
    # without the ruby program make install put there: the ruby's is
    # PROGRAM, in the AAR, and an app's Ruby links bin/ruby to it.
    private def merge_trees(stage)
      @roots.each_value do |root|
        %w[lib/ruby include bin].each do |folder|
          Dir.glob("**/*", base: File.join(root, folder)).each do |path|
            from = File.join(root, folder, path)
            to = File.join(stage, folder, path)
            next if File.directory?(from) || (folder == "bin" && path == "ruby")

            if File.exist?(to)
              raise "#{folder}/#{path} differs between the Android targets" unless FileUtils.identical?(from, to)
            else
              FileUtils.mkdir_p(File.dirname(to))
              FileUtils.cp(from, to, preserve: true)
            end
          end
        end
      end
    end

    # The AAR: a zip of MANIFEST and each ABI's libraries in jni/ABI/, which
    # an app's build merges into its own native libraries. Python's
    # zipfile writes it, since Ruby's standard library writes no zip file
    # and the builder runs with Ruby's core alone; mise.toml installs
    # Python.
    private def pack_aar(libraries, aar)
      folder = File.join(@build_dir, "aar")
      FileUtils.rm_rf(folder)
      FileUtils.mkdir_p(folder)
      File.write(File.join(folder, "AndroidManifest.xml"), MANIFEST)
      libraries.each do |target, files|
        FileUtils.mkdir_p(File.join(folder, "jni", target.abi))
        FileUtils.cp(files, File.join(folder, "jni", target.abi))
      end
      FileUtils.rm_f(aar)
      @builder.run("python3", "-m", "zipfile", "-c", File.expand_path(aar), "AndroidManifest.xml", "jni", chdir: folder)
    end
  end
end
