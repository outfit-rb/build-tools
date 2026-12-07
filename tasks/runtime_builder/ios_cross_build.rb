# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

class RuntimeBuilder
  # How iOS's Ruby, and the libraries it links, are cross-compiled with
  # Xcode's compilers (IOS includes it), kept apart from how the
  # XCFramework is packed so that the Ruby a build keeps (BuiltRuby)
  # depends on this file and not on the packing.
  module IOSCrossBuild
    # What iOS declares in its headers but forbids or lacks, for
    # configure (after xord/cruby's Rakefile, line 578): system, which
    # the SDK marks __IOS_PROHIBITED (_stdlib.h); syscall, deprecated
    # there and turned off on macOS too (configure.ac, lines 1155 to
    # 1165); getentropy, which the SDK does not declare; and dup3 and
    # pipe2, which are iOS 27's, past the iOS 15 floor. xord/cruby's list
    # also names backtrace, which the SDK has had since iPhone OS 2.0
    # (execinfo.h, line 39), and with which a [BUG] report lists the C
    # frames, as on macOS, so it is not here.
    MISSING = %w[system syscall __syscall getentropy dup3 pipe2].freeze

    # Ruby for each target: the one an earlier build kept from the same
    # inputs (BuiltRuby), or else one compiled here, and kept for the next
    # build. What is kept is what the packing reads of Ruby's build, which
    # is the part of it that its inputs make: each target's installed
    # tree, before it is finished (Mobile#finish_tree), its static and
    # shared libruby, and the source's list of bundled gems. A file the
    # packing reads from the build folder that is not among them is absent
    # from a kept Ruby (#kept_outputs).
    private def rubies
      store = @builder.built_rubies
      key = @builder.ruby_key
      return unpacked_rubies if store.unpack(key, Mobile::Rubies.new(rubies_dir, []))

      roots = compile_rubies
      store.keep(key, Mobile::Rubies.new(rubies_dir, kept_outputs))
      roots
    end

    # Each target's installed tree, by target, with its static libruby and
    # the source's list of bundled gems found where the compiler left them
    # in the folder #rubies unpacked.
    private def unpacked_rubies
      @source = ruby_source
      @archives = {}
      @builder.platform.targets.to_h do |target|
        @archives[target] = archives(ruby_build(target))
        [target, ruby_root(target)]
      end
    end

    # The paths, relative to rubies_dir, of what #rubies keeps.
    private def kept_outputs
      kept = @builder.platform.targets.flat_map { |target| [ruby_root(target), shared_libruby(target), *@archives.fetch(target)] }
      [*kept, File.join(ruby_source, "gems", "bundled_gems")].map { |path| path.delete_prefix("#{rubies_dir}/") }
    end

    # The shared libruby the build of +target+ links, whose install name
    # the packing reads.
    private def shared_libruby(target)
      File.join(ruby_build(target), "lib#{Mobile::SONAME}.dylib")
    end

    # Writes the stub sys/vnode.h the iOS SDK lacks (RubySource), then
    # compiles.
    private def compile_rubies
      @stub = File.join(@build_dir, "stub")
      RubySource.write_vnode_stub(@stub)
      super
    end

    private def edits
      %i[psych_extconf vm_dump ruby_c configure_macos_minimum file_c setproctitle_c]
    end

    private def host_triple(_target)
      "aarch64-apple-darwin"
    end

    private def sysroot(target)
      (@sysroots ||= {})[target.sdk] ||= @builder.capture("xcrun", "--sdk", target.sdk, "--show-sdk-path").strip
    end

    private def compiler(target, name = "clang")
      "#{@builder.capture('xcrun', '--sdk', target.sdk, '--find', name).strip} -target #{target.triple} -isysroot #{sysroot(target)}"
    end

    private def environment(target)
      { "CC" => compiler(target), "CXX" => compiler(target, "clang++"), "IPHONEOS_DEPLOYMENT_TARGET" => Mobile::IOS_MINIMUM }
    end

    # OpenSSL's own iOS targets; the Simulator's needs its own minimum
    # flag, since with -mios-version-min its assembly is tagged for
    # devices and the Simulator's link fails.
    private def openssl_environment(_target)
      { "IPHONEOS_DEPLOYMENT_TARGET" => Mobile::IOS_MINIMUM }
    end

    private def openssl_options(target)
      [(target.sdk == "iphonesimulator") ? "-mios-simulator-version-min=#{Mobile::IOS_MINIMUM}" : "-mios-version-min=#{Mobile::IOS_MINIMUM}"]
    end

    # Each extension is linked as a dynamic library, which iOS loads from
    # a framework, in place of configure's Darwin default of a bundle
    # (configure.ac, line 3188 at 4.1.0-preview1), against libruby, as
    # --enable-shared links it (lines 3193 to 3195), with room in its
    # header for the install name its framework gets. configure then
    # finds that iOS's linker warns of -undefined dynamic_lookup and
    # leaves it out (lines 3228 to 3249); #check_extension makes sure.
    # CFLAGS hides nothing: configure hides libruby's own names through
    # XCFLAGS (lines 1024 to 1029), which extensions do not take, and an
    # extension's Init function must stay exported for dln.c's dlsym.
    private def target_options(_target, deps)
      ffi = deps.fetch(:libffi)
      [
        *MISSING.map { |name| "ac_cv_func_#{name}=no" },
        "ac_cv_func_setpgrp_void=yes",
        "--with-libffi-dir=#{ffi}",
        "LDSHARED=$(CC) -dynamiclib -Wl,-headerpad_max_install_names",
        "CPPFLAGS=-I#{@stub} -I#{File.join(ffi, 'include')}",
        "CFLAGS=-Os",
        "LDFLAGS=-framework Security -L#{File.join(ffi, 'lib')}",
      ]
    end
  end
end
