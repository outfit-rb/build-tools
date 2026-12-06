# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "fileutils"

class RuntimeBuilder
  # The edits a runtime makes to Ruby's own source before it builds it:
  # the phones' and musl Linux's, and Windows' one (ruby_c_script_name).
  # Each replaces lines of Ruby 4.1.0-preview1's files that it names, and
  # raises when they are not there, so that a new Ruby
  # whose files moved on fails the build at the edit to look at again,
  # rather than building a Ruby that is quietly different. An edit that
  # takes a fix from Ruby's master leaves a Ruby that already has it
  # alone, so a snapshot of master builds too.
  module RubySource
    # The file each edit changes, relative to Ruby's source.
    FILES = {
      psych_extconf: "ext/psych/extconf.rb",
      vm_dump: "vm_dump.c",
      configure: "configure",
      configure_macos_minimum: "configure",
      configure_soname: "configure",
      openssl_extconf: "ext/openssl/extconf.rb",
      ruby_c: "ruby.c",
      ruby_c_source: "ruby.c",
      ruby_c_script_name: "ruby.c",
      ruby_c_load_path: "ruby.c",
      prism_compile_c: "prism_compile.c",
      load_c: "load.c",
      file_c: "file.c",
      process_c: "process.c",
      process_c_umask: "process.c",
      process_c_ids: "process.c",
      file_c_umask: "file.c",
      thread_pthread_c: "thread_pthread.c",
      thread_c: "thread.c",
      dir_c: "dir.c",
      setproctitle_c: "missing/setproctitle.c",
    }.freeze

    # Applies the edits named in +edits+ (keys of FILES) to the source
    # tree +source+.
    def self.apply(source, edits)
      edits.each { |edit| edit(source, edit) }
    end

    # Applies the one edit +edit+ (a key of FILES), given the arguments
    # after the file's text, to the source tree +source+.
    def self.edit(source, edit, *)
      path = File.join(source, FILES.fetch(edit))
      File.write(path, public_send(edit, File.read(path), *))
    end

    # psych's extconf.rb prefers pkg-config's yaml-0.1, which is the
    # build machine's libyaml (Homebrew's, on a Mac), over the libyaml
    # the build names with --with-libyaml-dir; xord/cruby's Rakefile
    # (lines 312 to 317, at 11d62c4) makes the same edit.
    def self.psych_extconf(text)
      replace(text, /^elsif pkg_config\(['"]yaml-[\d.]+['"]\)$/, "elsif false", "psych's extconf.rb asks pkg-config for yaml-0.1")
    end

    # vm_dump.c starts the command in RUBY_ON_BUG with system() when Ruby
    # crashes; iOS has no system(), and configure is told so
    # (ac_cv_func_system=no), as in xord/cruby's Rakefile (lines 299 to
    # 310).
    def self.vm_dump(text)
      replace(text, /^(\s*)int r = system\(buf\);\n/,
        "#if defined(HAVE_SYSTEM)\n\\1int r = system(buf);\n#else\n\\1int r = -1;\n#endif\n", "vm_dump.c calls system(buf)")
    end

    # configure appends -android to a target system that already names
    # Android (configure.ac, line 617 at 4.1.0-preview1), so a --host of
    # aarch64-linux-android gives a RUBY_PLATFORM of
    # aarch64-linux-android-android. Termux guards the line
    # (termux-packages, packages/ruby/android-sdk-level.patch); this guards
    # it in the generated configure, which needs no autoreconf.
    def self.configure(text)
      replace(text, /^(\s*)target_os=\$\{target_os\}-android$/,
        "\\1case $target_os in *android*) ;; *) target_os=${target_os}-android ;; esac", "configure appends -android")
    end

    # configure names a shared Ruby on Linux, Android's target_os among
    # it, lib$(RUBY_SO_NAME).so.$(RUBY_PROGRAM_VERSION), with a SONAME
    # of lib$(RUBY_SO_NAME).so.$(RUBY_API_VERSION) and the unversioned
    # name a link (configure.ac, lines 3568 to 3570 and 3618 to 3626 at
    # 4.1.0-preview1). Android's package installer extracts only a
    # native library whose name is lib*.so, so the library and its
    # SONAME, which each extension needs by that name, are both the
    # unversioned name, with no link, as configure names a shared Ruby
    # on macOS. Made where configure has just set
    # Linux's names, they reach rbconfig.rb too.
    def self.configure_soname(text)
      replace(text, /^(  linux\* \| gnu\* \| haiku\*\) :\n.*?\n\tLIBRUBY_ALIASES='\$\(LIBRUBY_SONAME\) lib\$\(RUBY_SO_NAME\)\.\$\(SOEXT\)'\n)/m,
        "\\1\tLIBRUBY_SO='lib$(RUBY_SO_NAME).$(SOEXT)'\n\tLIBRUBY_SONAME='$(LIBRUBY_SO)'\n\tLIBRUBY_ALIASES=''\n",
        "configure names Linux's shared Ruby")
    end

    # Where OpenSSL is linked into the openssl extension's own file, its
    # every call of X509_get_default_cert_file goes to Fledge's, which
    # the edit adds beside the extension's sources, where mkmf compiles
    # every C file it finds (CERTIFICATE_SOURCE), by
    # the linker's own --wrap, which the edit adds to the extension's
    # link after its checks, so that none of them is linked with it.
    def self.openssl_extconf(text)
      replace(text, /^create_makefile\("openssl"\)$/,
        "$DLDFLAGS << \" -Wl,--wrap=X509_get_default_cert_file\"\ncreate_makefile(\"openssl\")", "openssl's extconf.rb makes its Makefile")
    end

    # configure refuses a darwin target whose MAC_OS_X_VERSION_MIN_REQUIRED
    # is below 10.6 (configure.ac, lines 439 to 451 at 4.1.0-preview1, from
    # ruby/ruby 3e96f16643, "Require Mac OS X 10.6 or later"). An iOS
    # target is darwin too, and the iOS SDK's AvailabilityMacros.h, given
    # no macOS deployment target by clang
    # (__ENVIRONMENT_MAC_OS_X_VERSION_MIN_REQUIRED__), sets the macro to
    # 10.5 (lines 96 to 111), so configure stops with "Unsupported OS X
    # version is required". This keeps the check for a macOS target only,
    # in the generated configure, which needs no autoreconf.
    def self.configure_macos_minimum(text)
      replace(text, /^(\s*)#if MAC_OS_X_VERSION_MIN_REQUIRED < __MAC_10_6$/,
        "\\1#if defined(__ENVIRONMENT_MAC_OS_X_VERSION_MIN_REQUIRED__) && MAC_OS_X_VERSION_MIN_REQUIRED < __MAC_10_6",
        "configure requires Mac OS X 10.6")
    end

    # Built with --enable-load-relative, Ruby derives its prefix from the
    # path of the file that holds libruby (ruby.c, runtime_libruby_path,
    # lines 594 to 663 at 4.1.0-preview1). On Android that file sits in a folder
    # of native libraries alone, and an iOS app may keep Ruby's library
    # anywhere in its bundle, so ruby_embed_libruby_path lets the embedder
    # name the path Ruby would otherwise read from dladdr.
    def self.ruby_c(text)
      edited = replace(text, /^(#elif defined\(HAVE_DLADDR\)\n    Dl_info dli;\n    VALUE fname, path;\n    const void\* addr = .*\n)\n/,
        "\\1\n    extern const char *ruby_embed_libruby_path;\n" \
          "    if (ruby_embed_libruby_path) return rb_str_new_cstr(ruby_embed_libruby_path);\n\n",
        "ruby.c finds libruby with dladdr")
      "#{edited}\nconst char *ruby_embed_libruby_path;\n"
    end

    # Where Prism reads a Ruby file, pm_load_file (prism_compile.c, lines
    # 11034 to 11080 at 4.1.0-preview1), through which the main script
    # (ruby.c, prism_script, line 2277), load and require (load.c, line
    # 749), and RubyVM::InstructionSequence.compile_file (iseq.c, line
    # 2044) read theirs: an embedder may name, in +ruby_embed_source_path+,
    # a function that writes the path of the file to read in place of
    # the one asked for into a buffer, and returns nonzero when it did.
    # The path asked for stays the file's name, in __FILE__, $0,
    # backtraces, and every message, and a path the function does not
    # take, or with no function, is read as before. On Android a gem's
    # command in the app's bin folder is a link to the ruby program,
    # which Android lets an app run, and the runtime reads RubyGems'
    # wrapper kept apart in its place (runtime/mobile/commands.c). The lines it
    # adds are compiled for Android alone (<tt>__ANDROID__</tt>), so a Ruby
    # built for another system with the edit is the Ruby it would be without.
    # 4096 bytes is PATH_MAX on Linux and Android.
    def self.prism_compile_c(text)
      declared = "#ifdef __ANDROID__\n#include <stddef.h>\nint (*ruby_embed_source_path)(const char *, char *, size_t);\n#endif\n"
      read = "    const char *source_path = RSTRING_PTR(filepath);\n#ifdef __ANDROID__\n    char embed_source[4096];\n" \
        "    if (ruby_embed_source_path && ruby_embed_source_path(source_path, embed_source, sizeof embed_source)) source_path = embed_source;\n#endif\n"
      edited = replace(text,
        /^(pm_load_file\(pm_parse_result_t \*result, VALUE filepath, bool load_error\)\n\{\n    pm_source_init_result_t init_result;\n)    result->source = pm_source_mapped_new\(RSTRING_PTR\(filepath\), /,
        "\\1#{read}    result->source = pm_source_mapped_new(source_path, ", "pm_load_file maps the file it is given")
      "#{declared}#{replace(edited, /^(            \.fd = rb_cloexec_open\()RSTRING_PTR\(filepath\)(, args\.open_mode, 0\),)$/, '\1source_path\2', 'pm_load_file opens a pipe it is given')}"
    end

    # The same in parse.y's reader, open_load_file (ruby.c, lines 2914 to
    # 2984 at 4.1.0-preview1), which <tt>--parser=parse.y</tt> reads
    # every file with and Prism the main script's DATA (line 2298).
    def self.ruby_c_source(text)
      replace(text, /^(        int mode = MODE_TO_LOAD;\n)/,
        "\\1#ifdef __ANDROID__\n        char embed_source[4096];\n        extern int (*ruby_embed_source_path)(const char *, char *, size_t);\n" \
          "        if (ruby_embed_source_path && ruby_embed_source_path(fname, embed_source, sizeof embed_source)) fname = embed_source;\n#endif\n",
        "open_load_file opens the file it is given")
    end

    # The gate before load.c's lookup of statically linked extensions
    # (search_required, lines 1199 to 1218 at 4.1.0-preview1), which a
    # require that finds no file reaches. +extensions+ is the full name of
    # the bundled gem each linked extension belongs to, by the feature
    # its gem requires it as (bigdecimal.so). A desktop Ruby finds a
    # gem's shared object only in the gem's own folders, which RubyGems
    # adds to $LOAD_PATH as it activates the gem (Gem::BasicSpecification#full_require_paths,
    # lib/rubygems/basic_specification.rb, lines 184 to 195): the gem's
    # extension folder, named for the gem's full name, among them. So
    # the gate lets the lookup find a gem's linked extension only while
    # a folder of that name is on $LOAD_PATH. Without it, a plain
    # require "bigdecimal" finds the linked bigdecimal.so before RubyGems
    # activates the gem, whose lib/bigdecimal.rb then never loads
    # (lib/rubygems/core_ext/kernel_require.rb, lines 79 to 81 and 138 to
    # 148: RubyGems tries Ruby's own require first, and activates a gem
    # only when that fails).
    #
    # And where a require finds no file, the lookup then tries the
    # feature a linked extension is registered as for a name that asks
    # for the extension's file by its path or by DLEXT (LINKED_FEATURES),
    # and finds it loaded, or registered and through the gate
    # (LINKED_LOOKUP). A desktop finds the extension's file by such a
    # name (<tt>require_relative "adder/adder.so"</tt>, <tt>require
    # File.join(dir, "syslog_ext.bundle")</tt>, or <tt>require
    # "adder/adder.bundle"</tt> on a Mac), where a phone's Ruby registers
    # the extension only by its feature with ".so" (extinit.c, and
    # fledge_ruby_add_extension in <tt>runtime/mobile/fledge_ruby.c</tt>).
    #
    # A phone's Ruby links no bundled gem's extension in, so Mobile
    # gives none, and its gate lets every linked extension through:
    # the app's own gems', in libfledgeext.so on Android and in
    # FledgeExtensions.xcframework on iOS.
    def self.load_c(text, extensions)
      table = extensions.sort.map { |feature, full| "    {#{feature.dump}, #{full.dump}},\n" }.join
      gated = replace(text, /^(            if \(st_lookup\(&vm->static_ext_inits, \(st_data_t\)ftptr, NULL\))\) \{\n/,
        "\\1 && fledge_gem_extension_reachable_p(box, ftptr)) {\n", "search_required looks up a linked extension")
      linked = replace(gated, /^(        }\n)(    }\n\n    switch \(type\) \{\n)/, "\\1#{LINKED_LOOKUP}\\2",
        "search_required ends its lookup of linked extensions before it switches on the type of file it found")
      replace(linked, /^static int\nsearch_required\(/, "#{format(GATE, table:)}\n#{LINKED_FEATURES}\nstatic int\nsearch_required(",
        "load.c defines search_required")
    end

    # rb_group_member, which File::Stat#readable?, #writable?,
    # #executable?, and #grpowned? ask about a file of a group that is
    # not the process's own (file.c, lines 1834 to 1862 at
    # 4.1.0-preview1), takes what getgroups(0, NULL) returns for a
    # count, -1 too, and ALLOCV_N then raises ArgumentError ("malloc:
    # possible integer overflow"). In an iOS app getgroups fails with
    # EINVAL: configure builds Ruby on Darwin with _DARWIN_C_SOURCE
    # (configure.ac, line 1154), which selects Libc's getgroups in place
    # of the kernel's (unistd.h's getgroups$DARWIN_EXTSN), and that one
    # looks the process's user up with getpwuid and fails when it finds
    # none (Libc, sys/getgroups.c, lines 35 to 58 at Libc-1752.120.2), as
    # an iOS app finds no user for its own user ID. The edit answers that
    # the process is in no other group, as file.c answers where there is
    # no getgroups, so the check goes on to the file's permission bits for
    # others, as it does on a desktop for a group the user is not in.
    # Ruby's master has the same lines (file.c, lines 1956 to 1958 at
    # ee74a10ca9).
    def self.file_c(text)
      replace(text, /^(    groups = getgroups\(0, NULL\);\n)(    gary = ALLOCV_N\(GETGROUPS_T, v, groups\);\n)/,
        "\\1    if (groups == -1) return FALSE;\n\\2", "rb_group_member counts the groups with getgroups")
    end

    # rb_fork_ruby unlocks the fork lock in the child as in the parent,
    # but on FreeBSD (process.c, lines 4084 to 4095 at 4.1.0-preview1),
    # then destroys it and initializes it again (thread_pthread.c,
    # rb_thread_reset_fork_lock, lines 1454 to 1466). The parent's
    # thread holds it for writing across fork, and bionic's
    # pthread_rwlock_unlock refuses with EPERM a write lock whose writer
    # is not the calling thread, by thread ID (libc/bionic/pthread_rwlock.cpp,
    # lines 487 to 495 at 731631f), while the child's only thread has an
    # ID of its own, which fork's clone writes into it
    # (libc/bionic/fork.cpp, lines 36 to 50), so the child stops in
    # Ruby's [BUG] handler. Had it got past, bionic's
    # pthread_rwlock_destroy returns EBUSY for a lock that is held (lines
    # 255 to 262). Ruby's master resets the child's copy without
    # unlocking it (ruby/ruby e06b9da3f2, [Bug #22445], for macOS's
    # EBUSY), which these two edits take. A Ruby that has that commit
    # (master's release_fork_lock_after_fork) is left as it is.
    def self.process_c(text)
      return text if text.match?(FORK_RESET_UPSTREAM)

      replace(text, Regexp.new(Regexp.escape(FORK_UNLOCK)), FORK_RESET, "rb_fork_ruby releases the fork lock in the child but on FreeBSD")
    end

    # Process.spawn's, #exec's, and #system's umask: option, and
    # File.umask, pass the mask they are given to umask(2) as it is
    # (process.c, rb_execarg_run_options, line 3441, and file.c,
    # rb_file_s_umask, line 4485, at 4.1.0-preview1; the same at master
    # acc624e47b), so umask: -1 passes every bit set. Linux keeps a
    # mask's permission bits and drops the rest (kernel/sys.c, lines
    # 1906 to 1910 at v6.12, mask & S_IRWXUGO), and glibc's umask asks
    # the kernel. Ruby's build compiles with -D_FORTIFY_SOURCE=2
    # (configure.ac's hardenflags), with which bionic's sys/stat.h sends
    # a umask whose argument is not a constant to __umask_chk
    # (libc/include/bits/fortify/stat.h, lines 36 to 47 at 731631f),
    # and that aborts the process for a mask with any bit beyond 0777
    # (libc/bionic/fortify.cpp, lines 400 to 406). These two edits keep
    # the permission bits before the call, as the kernel would.
    def self.process_c_umask(text)
      replace(text, /^(        mode_t oldmask = umask\(mask)\);/, "\\1 & 0777);", "rb_execarg_run_options calls umask with the option's mask")
    end

    # Android's seccomp filter for apps ends a process that calls setgid,
    # setuid, setregid, setreuid, setresgid, or setgroups (bionic,
    # libc/SECCOMP_BLOCKLIST_APP.TXT, lines 9 to 30 at 731631f), and
    # bionic's setegid calls setresgid and its initgroups setgroups. An
    # app's process has no CAP_SETUID or CAP_SETGID, so Linux's answer to
    # each is settled without the call (kernel/sys.c at v6.12:
    # __sys_setregid, lines 381 to 435; __sys_setgid, 447 to 480;
    # __sys_setreuid, 538 to 617; __sys_setuid, 619 to 674;
    # __sys_setresgid, 778 to 835; and kernel/groups.c, may_setgroups,
    # for setgroups): an ID the process already has as its real,
    # effective, or saved one may be asked for, as the rules for each
    # call say, and any other is EPERM, as setgroups always is. This edit
    # gives process.c its own of each, under its own name, which answer
    # so: a group ID's changes, which no allowed call could make, succeed
    # only when they change nothing, and a user ID's go through
    # setresuid, which the filter allows. Ruby is then built with them,
    # where it raised NotImplementedError (RuntimeBuilder::Android::CONFIGURE),
    # and so with Process.maxgroups=, which only stores a number but
    # which Ruby defines only where configure found setgroups (process.c,
    # line 6835 at 4.1.0-preview1).
    def self.process_c_ids(text)
      replace(text, /^(#include "hrtime.h"\n#include "internal.h"\n)/, "\\1#{UNPRIVILEGED_IDS}", "process.c includes internal.h")
    end

    # The C after process.c's includes that answers for the calls
    # Android's filter stops, as Linux answers a process without the
    # capabilities.
    UNPRIVILEGED_IDS = <<~C
      #if defined(__ANDROID__)
      /* Fledge: Android's seccomp filter ends an app that calls these, and
         an app has no CAP_SETUID or CAP_SETGID, so they answer as Linux's
         kernel/sys.c does for such a process, without the calls it stops. */
      static int
      fledge_id_in(unsigned int id, unsigned int real, unsigned int effective, unsigned int saved)
      {
          return id == real || id == effective || id == saved;
      }

      static int
      fledge_refuse(void)
      {
          errno = EPERM;
          return -1;
      }

      /* A group ID change no allowed call can make: it succeeds when it
         changes nothing, and is EPERM otherwise. */
      static int
      fledge_keep_gids(gid_t real, gid_t effective, gid_t saved)
      {
          gid_t old_real, old_effective, old_saved;
          if (getresgid(&old_real, &old_effective, &old_saved) != 0) return -1;
          if (real == old_real && effective == old_effective && saved == old_saved) return 0;
          return fledge_refuse();
      }

      static int
      fledge_setresgid(gid_t real, gid_t effective, gid_t saved)
      {
          gid_t r, e, s;
          if (getresgid(&r, &e, &s) != 0) return -1;
          if ((real != (gid_t)-1 && !fledge_id_in(real, r, e, s)) || (effective != (gid_t)-1 && !fledge_id_in(effective, r, e, s)) ||
              (saved != (gid_t)-1 && !fledge_id_in(saved, r, e, s))) return fledge_refuse();
          return fledge_keep_gids(real == (gid_t)-1 ? r : real, effective == (gid_t)-1 ? e : effective, saved == (gid_t)-1 ? s : saved);
      }

      static int
      fledge_setregid(gid_t real, gid_t effective)
      {
          gid_t r, e, s;
          if (getresgid(&r, &e, &s) != 0) return -1;
          if (real != (gid_t)-1 && real != r && real != e) return fledge_refuse();
          if (effective != (gid_t)-1 && !fledge_id_in(effective, r, e, s)) return fledge_refuse();
          gid_t new_real = real == (gid_t)-1 ? r : real, new_effective = effective == (gid_t)-1 ? e : effective;
          int resave = real != (gid_t)-1 || (effective != (gid_t)-1 && effective != r);
          return fledge_keep_gids(new_real, new_effective, resave ? new_effective : s);
      }

      static int
      fledge_setgid(gid_t gid)
      {
          gid_t r, e, s;
          if (gid == (gid_t)-1) {
              errno = EINVAL;
              return -1;
          }
          if (getresgid(&r, &e, &s) != 0) return -1;
          if (gid != r && gid != s) return fledge_refuse();
          return fledge_keep_gids(r, gid, s);
      }

      static int
      fledge_setegid(gid_t gid)
      {
          return fledge_setresgid((gid_t)-1, gid, (gid_t)-1);
      }

      static int
      fledge_setgroups(size_t size, const gid_t *list)
      {
          (void)size;
          (void)list;
          return fledge_refuse();
      }

      static int
      fledge_initgroups(const char *user, gid_t group)
      {
          (void)user;
          (void)group;
          return fledge_refuse();
      }

      static int
      fledge_setreuid(uid_t real, uid_t effective)
      {
          uid_t r, e, s;
          if (getresuid(&r, &e, &s) != 0) return -1;
          if (real != (uid_t)-1 && real != r && real != e) return fledge_refuse();
          if (effective != (uid_t)-1 && !fledge_id_in(effective, r, e, s)) return fledge_refuse();
          uid_t new_effective = effective == (uid_t)-1 ? e : effective;
          int resave = real != (uid_t)-1 || (effective != (uid_t)-1 && effective != r);
          return setresuid(real, effective, resave ? new_effective : (uid_t)-1);
      }

      static int
      fledge_setuid(uid_t uid)
      {
          uid_t r, e, s;
          if (uid == (uid_t)-1) {
              errno = EINVAL;
              return -1;
          }
          if (getresuid(&r, &e, &s) != 0) return -1;
          if (uid != r && uid != s) return fledge_refuse();
          return setresuid((uid_t)-1, uid, (uid_t)-1);
      }

      #define setresgid fledge_setresgid
      #define setregid fledge_setregid
      #define setgid fledge_setgid
      #define setegid fledge_setegid
      #define setgroups fledge_setgroups
      #define initgroups fledge_initgroups
      #define setreuid fledge_setreuid
      #define setuid fledge_setuid
      #endif
    C

    def self.file_c_umask(text)
      replace(text, /^(        omask = umask\(NUM2MODET\(argv\[0\]\))\);/, "\\1 & 0777);", "rb_file_s_umask calls umask with its argument")
    end

    def self.thread_pthread_c(text)
      replace(text, /^(rb_thread_reset_fork_lock\(void\)\n\{\n).*?^\}\n/m, "\\1#{RESET_FORK_LOCK}}\n",
        "rb_thread_reset_fork_lock destroys and initializes the lock")
    end

    # Thread#name= names the native thread of a thread that has ended
    # (thread.c, rb_thread_setname, lines 3977 to 3980 at
    # 4.1.0-preview1), whose pthread_t the C library has freed with the
    # thread. bionic looks a pthread_t up among its live threads and,
    # for an app that targets API level 26 or later, aborts on one it
    # does not find (libc/bionic/pthread_internal.cpp,
    # __pthread_internal_find, lines 96 to 125 at 731631f), as
    # pthread_setname_np does (libc/bionic/pthread_setname_np.cpp, line
    # 98). Ruby's master names only a thread that has not ended
    # (ruby/ruby 6fdd452087, [Bug #22471]), which this takes, and a Ruby
    # that has that commit is left as it is.
    def self.thread_c(text)
      return text if text.match?(/target_th->has_dedicated_nt &&\s+target_th->status != THREAD_KILLED\) \{/)

      replace(text, /^(    if \(threadptr_initialized\(target_th\) && target_th->has_dedicated_nt)\) \{\n/,
        "\\1 &&\n        target_th->status != THREAD_KILLED) {\n", "rb_thread_setname names the native thread")
    end

    # On Windows, Ruby reads its command line as UTF-8 (win32/win32.c,
    # rb_w32_sysinit) and then converts the script's name, and the real
    # path it runs the script by, to the locale's encoding, which is the
    # console's code page when there is a console, replacing every
    # character that code page lacks with "?" (ruby.c, process_options,
    # the two calls of str_conv_enc with uenc and lenc, at Ruby
    # 4.1.0-preview1 and at master 9edafa91ca). A script in a folder named
    # outside that code page, as an app unpacked under "My Apps\日本" is
    # under code page 437, then fails to load ("Invalid argument"), where
    # the same script in a folder the code page can name loads. This makes
    # both conversions the one Ruby already makes for $LOAD_PATH a few
    # lines on: rb_str_conv_enc, which converts a name the locale's
    # encoding can hold, as before, and leaves any other as UTF-8, so that
    # it still names the file.
    def self.ruby_c_script_name(text)
      text = replace(text, /^(        opt->script_name = )str_conv_enc(\(opt->script_name, uenc, lenc\);)$/, "\\1rb_str_conv_enc\\2",
        "ruby.c converts the script's name to the locale's encoding")
      replace(text, /^(                path = )str_conv_enc(\(path, uenc, lenc\);)$/, "\\1rb_str_conv_enc\\2",
        "ruby.c converts the script's real path to the locale's encoding")
    end

    # Ruby makes its own $LOAD_PATH entries, from the folder its DLL is in,
    # as strings with no encoding (ASCII-8BIT; ruby.c, ruby_init_loadpath,
    # RUBY_RELATIVE), and on Windows then converts each from UTF-8 to the
    # locale's encoding (process_options, rb_str_conv_enc with uenc and
    # lenc). Where the locale's encoding cannot hold a folder's name, as
    # code page 437 cannot hold "日本", that conversion leaves the entry
    # as it was, with no encoding, so rbconfig.rb's folder, Gem.dir, and
    # every path made from them cannot be joined with a UTF-8 path outside
    # ASCII ("incompatible character encodings: UTF-8 and BINARY"), which
    # Bundler's setup of an app in such a folder does. This gives such an
    # entry UTF-8, its encoding, as the same loop gives an entry it
    # converts the locale's, with copy_str, the function the loop uses
    # where Ruby reads paths in the locale's encoding.
    #
    # The loop runs only where the locale's encoding differs from UTF-8
    # (the condition uenc != lenc). Ruby's locale on Windows is the
    # console's code page, or, where the process has no console, its ANSI
    # code page (localeinit.c, locale_charmap, which asks GetConsoleCP
    # before GetACP), and the launcher's manifest declares UTF-8 as the
    # ANSI code page. Under code page 65001, or with no console, the loop
    # is skipped and every entry stays ASCII-8BIT, so Bundler stops as
    # above. This runs the loop whatever the locale, so that each entry
    # ends as UTF-8 there too.
    def self.ruby_c_load_path(text)
      text = replace(text, /^(    if \()IF_UTF8_PATH\(uenc != lenc, 1\)(\) \{\n        rb_len_t i;\n        VALUE load_path = box->load_path;)$/,
        "\\1IF_UTF8_PATH(true, 1)\\2", "ruby.c converts $LOAD_PATH entries to the locale's encoding only where it differs from UTF-8")
      replace(text, /^(            VALUE newpath = rb_str_conv_enc\(path, uenc, lenc\);\n            if \(newpath == path)\) continue;$/,
        "\\1 && !(newpath = copy_str(path, uenc, !mark))) continue;",
        "ruby.c leaves a $LOAD_PATH entry the locale's encoding cannot hold as it was")
    end

    # dir.c reads each entry's type from readdir's d_type only where the
    # C library defines IFTODT (lines 229 to 233 at 4.1.0-preview1), and
    # bionic's dirent.h defines DT_UNKNOWN but not IFTODT
    # (libc/include/dirent.h at 731631f), so Ruby on Android stats every
    # entry a glob reads. That stat is glob_helper's one call that gives
    # fstatat, relative to a base: Dir's descriptor, the entry's path
    # with the base's own path before it (line 3127), where its call for
    # a symbolic link takes the path relative to the base (at_subpath,
    # line 3135), so a Dir opened by a relative path found nothing. glibc
    # defines IFTODT (dirent/dirent.h), and Linux's Ruby takes each
    # entry's type from d_type and makes that stat only for an entry of
    # type DT_UNKNOWN. This defines IFTODT as glibc does, so Android's
    # Ruby reads entries as Linux's does.
    def self.dir_c(text)
      replace(text, /^(#if defined\(IFTODT\) && defined\(DT_UNKNOWN\)\n)/,
        "#if !defined(IFTODT) && defined(DT_UNKNOWN)\n# define IFTODT(mode) (((mode) & 0170000) >> 12)\n#endif\n\\1",
        "dir.c emulates IFTODT where it is missing")
    end

    # $0= and Process.setproctitle write the title over the argv Ruby was
    # started with (missing/setproctitle.c, setproctitle, lines 193 to 232
    # at 4.1.0-preview1, given argv by ruby.c, line 3259), where the
    # kernel reads a process's command line (/proc/PID/cmdline). An
    # Android app's Ruby is a library in a process the zygote forked, and
    # its argv is one fledge_ruby_run allocates, so the title went
    # nowhere the kernel looks. Android names the process by writing the
    # zygote's own argument area: AndroidRuntime::setArgv0 clears it and
    # copies the name in, cut to its length (core/jni/AndroidRuntime.cpp,
    # lines 328 to 347 at android-14.0.0_r1), and hides the call from
    # apps. The kernel names that area in /proc/self/stat (arg_start and
    # arg_end, fields 48 and 49, proc(5)), so where argv[0] is not in it,
    # compat_init_setproctitle's edit points setproctitle there, which
    # then clears and writes it as setArgv0 does. Where the environment's
    # strings follow that area (env_start and env_end, fields 50 and 51),
    # a longer title goes on into them, as Linux's Ruby writes on into
    # its own (compat_init_setproctitle, lines 155 to 166) once it has
    # copied them, and the kernel reads it there only then
    # (fs/proc/base.c, get_mm_cmdline, lines 313 to 320 at v6.12). A ruby program the app
    # starts has its argv in its own area, and keeps Ruby's way. Neither
    # renames a thread: setArgv0 names the thread that calls it, Android's
    # main thread, where Ruby's runs on a thread of its own, and Linux's
    # Ruby leaves the kernel's name for its process as it was.
    #
    # An iOS app's Ruby is given an argv fledge_ruby_run allocates too,
    # where Darwin reads a process's arguments from the strings its
    # process started with (sysctl's KERN_PROCARGS2, which ps reads), so
    # the title went nowhere there either (measured in the Simulator,
    # 2026-11-12: ps and KERN_PROCARGS2 still showed the executable's
    # path). Darwin keeps the process's own argv for anyone to find
    # (_NSGetArgc and _NSGetArgv, crt_externs.h, in the iOS SDK), so
    # there compat_init_setproctitle measures that argv instead of the
    # one it was given, and Ruby then writes over the process's own
    # strings, as macOS's Ruby, started by the kernel, does.
    def self.setproctitle_c(text)
      found = replace(text, /^(void\ncompat_init_setproctitle\(int argc, char \*argv\[\]\)\n\{\n)/,
        "#{ARGUMENT_AREA}\n\\1#{PROCESS_ARGUMENTS}", "setproctitle.c defines compat_init_setproctitle")
      replace(found, %r{^(\talloc_environ\[i\] = environ\[i\] = NULL;\n)(#endif /\* SPT_REUSEARGV \*/\n\}\n)},
        "\\1#if defined(__ANDROID__)\n\tfledge_use_process_argument_area(argv[0]);\n#endif\n\\2",
        "compat_init_setproctitle copies environ")
    end

    # The first lines of compat_init_setproctitle on Darwin: the argv the
    # process started with, in place of the one Ruby was given.
    PROCESS_ARGUMENTS = <<~C
      #if ALLOCATE_ENVIRON && defined(__APPLE__)
      \tif (*_NSGetArgv() != NULL && argv != *_NSGetArgv()) {
      \t\targc = *_NSGetArgc();
      \t\targv = *_NSGetArgv();
      \t}
      #endif
    C

    # The C before compat_init_setproctitle that finds an Android
    # process's argument area, and on Darwin the declarations of the
    # process's own argv.
    ARGUMENT_AREA = <<~C
      #if ALLOCATE_ENVIRON && defined(__APPLE__)
      #include <crt_externs.h>
      #endif
      #if ALLOCATE_ENVIRON && defined(__ANDROID__)
      #include <stdint.h>
      #include <stdio.h>
      #include <string.h>
      /* Fledge: where argv[0] is not in the process's own argument area, as
         an Android app's Ruby's is not, the title goes into that area, which
         the kernel names in /proc/self/stat, as Android's setArgv0 puts a
         process's name there. */
      static void
      fledge_use_process_argument_area(const char *argv0)
      {
          char stat[2048];
          unsigned long start, end, env_start, env_end;
          FILE *file = fopen("/proc/self/stat", "re");
          if (file == NULL) return;
          size_t size = fread(stat, 1, sizeof(stat) - 1, file);
          fclose(file);
          stat[size] = 0;
          char *field = strrchr(stat, ')');
          for (int number = 3; field != NULL && number <= 48; number++) field = strchr(field + 1, ' ');
          if (field == NULL || sscanf(field, "%lu %lu %lu %lu", &start, &end, &env_start, &env_end) != 4 || end <= start) return;
          if ((uintptr_t)argv0 >= start && (uintptr_t)argv0 < end) return;
          argv_start = (char *)start;
          argv_len = argv_env_len = end - start;
          /* As Linux's Ruby writes on into the environment's strings, which
             compat_init_setproctitle has copied, where the kernel reads a
             title on into them: when they follow the arguments. */
          if (env_start == end && env_end > env_start) argv_env_len = env_end - start;
      }
      #endif
    C

    # rb_fork_ruby's release of the fork lock after fork, at
    # 4.1.0-preview1.
    FORK_UNLOCK = <<~C
              if (
      #if defined(__FreeBSD__)
                  pid != 0 &&
      #endif
                  true) {
                  rb_thread_release_fork_lock();
              }
              if (pid == 0) {
                  rb_thread_reset_fork_lock();
              }
    C

    #--
    # SPDX-SnippetBegin
    # SPDX-License-Identifier: Ruby OR BSD-2-Clause
    # SPDX-SnippetCopyrightText: Douglas Eichelberger
    # SPDX-SnippetComment: From ruby/ruby e06b9da3f20455ba4cff99a7821f013b7bdde5de,
    #   "Reset the fork lock in the child without unlocking it" (process.c,
    #   release_fork_lock_after_fork, and thread_pthread.c,
    #   rb_thread_reset_fork_lock).
    #++
    FORK_RESET = <<~C.gsub(/^/, " " * 8)
      if (pid == 0) {
          rb_thread_reset_fork_lock();
      }
      else {
          rb_thread_release_fork_lock();
      }
    C

    # FORK_RESET as ruby/ruby e06b9da3f2 itself lays it out, in
    # release_fork_lock_after_fork, whatever its indent.
    FORK_RESET_UPSTREAM = /if \(pid == 0\) \{\s+rb_thread_reset_fork_lock\(\);\s+\}\s+else \{\s+rb_thread_release_fork_lock\(\);/

    RESET_FORK_LOCK = <<~C.gsub(/^/, " " * 4)
      // On macOS the child's copy still counts a thread waiting for this lock
      // at fork: unlocking it leaves kernel state that later waiters hang on,
      // and destroying or initializing it fails with EBUSY.
      rb_thread_fork_rw_lock = (pthread_rwlock_t)PTHREAD_RWLOCK_INITIALIZER;
    C
    #--
    # SPDX-SnippetEnd
    #++

    # The gate's C, before search_required; %<table>s is each gem's
    # extension feature with its gem's full name.
    GATE = <<~C
      /* Fledge: each bundled gem's extension this Ruby links in, by the
         feature it is registered as, with the full name of its gem, and
         then NULL. */
      static const char *const fledge_gem_extensions[][2] = {
      %<table>s    {NULL, NULL},
      };

      /* Whether the linked extension +feature+ may be found: always, but for
         a gem's, which only while a folder named for its gem is on
         $LOAD_PATH, as RubyGems puts the gem's extension folder there when
         it activates the gem. */
      static int
      fledge_gem_extension_reachable_p(const rb_box_t *box, const char *feature)
      {
          for (size_t i = 0; fledge_gem_extensions[i][0] != NULL; i++) {
              if (strcmp(feature, fledge_gem_extensions[i][0]) != 0) continue;
              const char *gem = fledge_gem_extensions[i][1];
              long length = (long)strlen(gem);
              VALUE load_path = get_expanded_load_path((rb_box_t *)box);
              for (long j = 0; j < RARRAY_LEN(load_path); j++) {
                  VALUE folder = RARRAY_AREF(load_path, j);
                  const char *name = RSTRING_PTR(folder);
                  long size = RSTRING_LEN(folder);
                  if (size > length && name[size - length - 1] == '/' && memcmp(name + size - length, gem, length) == 0) return 1;
              }
              return 0;
          }
          return 1;
      }
    C

    # The C before search_required that turns the name of an extension's
    # file that a require found no file for into the features a linked
    # extension may be registered as: with DLEXT (".bundle" on iOS) made
    # ".so", as Ruby registers each one (extinit.c), and, for an absolute
    # path, made relative to each folder on $LOAD_PATH that holds it,
    # where a desktop's RubyGems leaves an extension's file: a gem's
    # require path for an extconf.rb's, its extension folder for a
    # bundled gem's. An absolute path with no extension gets ".so", as
    # Ruby's own lookup gives a feature. A relative name with ".so", or
    # none, was looked up already.
    LINKED_FEATURES = <<~C
      /* Fledge: the features a linked extension may be registered as, for
         +name+, the name of an extension's file that a require found no
         file for; none for any other name. */
      static VALUE
      fledge_linked_features(const rb_box_t *box, VALUE name)
      {
          VALUE features = rb_ary_new();
          const char *text = RSTRING_PTR(name);
          long length = RSTRING_LEN(name), stem = length, dlext = (long)strlen(DLEXT);
          const char *slash = memrchr(text, '/', length);
          const char *dot = memrchr(text, '.', length);
          int dlext_p = 0;
          if (dot && (!slash || dot > slash)) {
              long suffix = length - (dot - text);
              if (suffix == dlext && memcmp(dot, DLEXT, dlext) == 0 && strcmp(DLEXT, ".so") != 0) dlext_p = 1;
              else if (suffix != 3 || memcmp(dot, ".so", 3) != 0) return features;
              stem = dot - text;
          }
          if (!rb_is_absolute_path(text)) {
              if (dlext_p) rb_ary_push(features, rb_str_cat_cstr(rb_str_new(text, stem), ".so"));
              return features;
          }
          VALUE load_path = get_expanded_load_path((rb_box_t *)box);
          for (long j = 0; j < RARRAY_LEN(load_path); j++) {
              VALUE folder = RARRAY_AREF(load_path, j);
              long size = RSTRING_LEN(folder);
              if (size + 1 < stem && text[size] == '/' && memcmp(text, RSTRING_PTR(folder), size) == 0) {
                  rb_ary_push(features, rb_str_cat_cstr(rb_str_new(text + size + 1, stem - size - 1), ".so"));
              }
          }
          return features;
      }
    C

    # The C at the end of search_required's lookup of linked extensions,
    # for a require that found no file (+type+ 0): for each feature
    # fledge_linked_features gives, the feature already loaded, which a
    # second require of the path then finds, though Ruby deletes a
    # registration once it has run it (run_static_ext_init), or else the
    # registered one, through the gate, which the require then runs and
    # records in $LOADED_FEATURES by its feature, as it does a linked
    # extension it finds by its feature.
    LINKED_LOOKUP = <<~C.gsub(/^(?=.)/, " " * 8)
      if (type == 0) {
          VALUE fledge_features = fledge_linked_features(box, tmp);
          for (long i = 0; i < RARRAY_LEN(fledge_features); i++) {
              VALUE feature = RARRAY_AREF(fledge_features, i);
              const char *name = RSTRING_PTR(feature);
              if (rb_feature_p(box, name, name + RSTRING_LEN(feature) - 3, FALSE, FALSE, &loading)) {
                  if (loading) *path = rb_filesystem_str_new_cstr(loading);
                  return 's';
              }
              if (st_lookup(&vm->static_ext_inits, (st_data_t)name, NULL) && fledge_gem_extension_reachable_p(box, name)) {
                  *path = rb_filesystem_str_new_cstr(name);
                  return 's';
              }
          }
      }
    C

    # Writes sys/vnode.h into the folder +stub+, which a build puts first
    # on its include path: the iOS SDK lacks it, and dir.c includes it on
    # Apple systems for the vnode types and file system tags it uses.
    #--
    # SPDX-SnippetBegin
    # SPDX-License-Identifier: MIT
    # SPDX-SnippetCopyrightText: 2014 xord.org
    # SPDX-SnippetComment: The stub sys/vnode.h from xord/cruby's Rakefile,
    #   lines 553 to 560, at 11d62c4.
    #++
    VNODE = <<~H
      #ifndef DUMMY_VNODE_H_INCLUDED
      #define DUMMY_VNODE_H_INCLUDED
      enum {VREG = 1, VDIR = 2, VLNK = 5, VT_HFS = 16, VT_CIFS = 23};
      #endif
    H
    #--
    # SPDX-SnippetEnd
    #++

    def self.write_vnode_stub(stub)
      FileUtils.mkdir_p(File.join(stub, "sys"))
      File.write(File.join(stub, "sys", "vnode.h"), VNODE)
    end

    private_class_method def self.replace(text, pattern, replacement, what)
      raise "Ruby's source has changed: an edit expects #{what}, and it does not" unless text.match?(pattern)

      text.sub(pattern, replacement)
    end
  end
end
