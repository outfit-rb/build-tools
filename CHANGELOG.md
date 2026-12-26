# Changelog

All notable changes to outfit-rb/build-tools, for the repositories that
call its reusable workflows, are in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Releases follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html)
for what a caller relies on: the reusable workflows `rubies.yml`,
`source.yml`, `pins.yml`, `ruby-watch.yml`, `ruby-issues.yml`, `vulnerabilities.yml`, and
`docs.yml`,
their inputs and secrets, the commands of `.github/scripts/ruby-source.sh`,
the layout of what a caller declares through them, and the versions of
the libraries, tools, and images that the build code can build a ruby
with. A new optional input, or a new
version that the build code can build with, is no breaking change. An
input taken out, renamed, or made required, a change to the layout a
caller declares, and a version that the build code can no longer build
with are breaking changes. The pins in this repository's `inputs/`,
which a caller that declares no `pins` builds from, are not part of what
a caller relies on.

## [Unreleased]

## [1.8.0] - 2026-12-26

### Added

- `rubies.yml` builds rubies for visionOS 1.0 and later when you set its input `visionos: true`. Your release then has `ruby-VERSION.visionos.tar.gz` and `ruby-VERSION.visionos_optin.tar.gz`, each with its notices and SBOM, and the opt-in one with its sources. In each archive is an `OutfittedRuby.xcframework` with a slice for devices, `xros-arm64`, and one for the Simulator, `xros-arm64-simulator`. To take them, also add the platform `visionos` to your `licenses.yml`, under `platforms` and in the `platforms` of each entry that lists `ios`, as this repository's `inputs/licenses.yml` has it, and give a commit of outfit-rb/patches from 818b001 on. The job `Build visionos` runs ruby/spec in the visionOS Simulator. Without the input, your release has the files it had, whatever your `licenses.yml` lists.

## [1.7.0] - 2026-12-26

### Added

- `rubies.yml` builds rubies for visionOS 1.0 and later when you set its input `visionos: true`. Your release then has `ruby-VERSION.visionos.tar.gz` and `ruby-VERSION.visionos_optin.tar.gz`, each with its notices and SBOM, and the opt-in one with its sources. In each archive is an `OutfittedRuby.xcframework` with a slice for devices, `xros-arm64`, and one for the Simulator, `xros-arm64-simulator`. To take them, also add the platform `visionos` to your `licenses.yml`, under `platforms` and in the `platforms` of each entry that lists `ios`, as this repository's `inputs/licenses.yml` has it, and give a commit of outfit-rb/patches from 818b001 on. The job `Build visionos` runs ruby/spec in the visionOS Simulator. In this version it fails after the build, because `tasks/ruby_spec/allowed.yml` doesn't list what visionOS's rubies may skip, so wait for a version that lists it before you set the input. Without the input, your release has the files it had, whatever your `licenses.yml` lists.
- The page that `docs.yml` writes at `page` has a list for visionOS once your newest release has a ruby for it.

### Changed

- The check of a platform's rubies fails for an example of ruby/spec that skips itself, and for a method that Ruby defines and the ruby doesn't implement, when neither is listed for the platform. Each was a warning. Such a ruby holds your release or, with `report-failures`, is left out of it, until a version of this repository lists what it skips or lacks.
- `ruby-issues.yml`'s issue of the lists of ruby/spec no longer has the examples that a ruby skipped and nobody listed, since such a ruby fails.
- `docs.yml` writes the page of the exceptions, and the regions, of a release that this version or a later one built from another file of this repository, `.config/alibi/ruby-spec-allowed.kdl`. The `docs.yml` of an earlier version leaves the page and the regions of such a release as they are, and updates the rest of the docs. To have them follow the release, move your pin of `docs.yml` to this version or a later one.

### Deprecated

- Listing `OutfittedRuby.xcframework/xros-arm64/` and `OutfittedRuby.xcframework/xros-arm64-simulator/` in the `prefixes` of `ios`, in your `licenses.yml`, which puts visionOS's slices in the `ios` rubies. A later major version won't build them there. Set `visionos: true` instead.

## [1.6.0] - 2026-12-26

### Added

- `rubies.yml` builds Ruby for visionOS 1.0 and later into the `OutfittedRuby.xcframework` of the `ios` rubies, default and opt-in, when your `licenses.yml` lists its slices: `xros-arm64` for devices and `xros-arm64-simulator` for the Simulator. To take them, add `OutfittedRuby.xcframework/xros-arm64/` and `OutfittedRuby.xcframework/xros-arm64-simulator/` to the `prefixes` of `ios`, under `platforms`. The `ios` job then also runs ruby/spec in the visionOS Simulator, and fails for an example that isn't listed for iOS. It takes about twice as long. Without them, your rubies are the ones you had.

### Changed

- The check of the `ios` rubies also loads a gem's C extension from a framework in its app, and fails unless the extension can call `rb_nogvl` and `rb_thread_lock_native_thread`, and can be called from a Ractor.
- The `ios` job of `rubies.yml` can run for 240 minutes, where it could for 120.

## [1.5.0] - 2026-12-26

### Changed

- The page that `docs.yml` writes at `page` is titled "Exceptions to Ruby's specs". It says what is listed and what isn't, counts each platform's exceptions, lists what every platform shares once, under "Every platform", shows exceptions in tables, and folds a table of more than 10. The headings of the platforms, and so the links to them, are the same. The page links to `rubies.md`, in the same folder. The regions of other pages have the same tables.

## [1.4.0] - 2026-12-26

### Added

- The `notices/NOTICES.txt` of each ruby that `rubies.yml` builds lists the copyright lines of the source files that its components are compiled from, under the license each file gives, and has the words of those terms, when your `licenses.yml` has `code` and `terms`. The build of a ruby then fails when a source file speaks of copyright or terms in words that `terms` doesn't list, when it is under a license that its component's entry doesn't give, when the entry's version isn't its pin's, or when a pattern of `files` in `code` matches nothing. A map without them builds as before. To take it, change these in one commit, as this repository's `inputs/` has them:
  - in `licenses.yml`, the tables `code` and `terms`; each entry of `components` that you lack, or that differs from yours, for its `pin`, `code`, `license`, `notice`, or `legal`; and the entries `bigdecimal`, `nkf`, and `rbs` of `gems`;
  - in `sources.yml`, `src` under `ruby-build.rust`, and the pin `alpine-rust`. `pins.yml` moves the first with Rust. When it moves Alpine's Rust to another version, move `alpine-rust` and the licenses in `notices/rust-crates/` by hand;
  - in `notices/`, the folders `gcc`, `glibc-start`, `llvm-runtime`, and `rust-crates`, and the files `rust/unicode.txt` and `bionic/NOTICE`.
- `pins.yml` moves the entries `gcc-runtime-windows` and `compiler-rt-windows` of your `licenses.yml` with MSYS2's packages, when it has them. They take the place of `gcc-runtime-msys2` and `compiler-rt`, and describe the runtime code of the compilers that build the Windows rubies.

## [1.3.0] - 2026-12-26

### Added

- The check of `rubies.yml` gives a warning for each method that a ruby defines and doesn't implement, such as `Process.fork` on Windows, when `tasks/ruby_spec/exceptions.yml` doesn't list it for the platform.

### Fixed

- `docs.yml` updates your docs after a release whose `.github/workflows/ci.yml` calls no `rubies.yml`, as outfit-rb/builds v1.0.0's does. It takes the lists of what the rubies fail, skip, or lack from the commit at which that file calls any workflow of this repository. When it finds no one such commit, or GitHub no longer has it, the run gives a warning, leaves those lists as they are, and updates the rest. Before, every run failed until your next release.

## [1.2.0] - 2026-12-26

### Added

- `String#crypt` works in the default `x86_64-linux` and `aarch64-linux` rubies that `rubies.yml` builds from Ruby 4.1, where it raised `NotImplementedError`, when your pins have musl's `crypt`. It gives the opt-in rubies' hash for each traditional DES, extended DES, MD5, bcrypt, SHA-256, and SHA-512 salt, and the ruby doesn't use the computer's libcrypt. The opt-in rubies, which hold libxcrypt, take more kinds of salt, such as yescrypt (`$y$`), for which the default ones raise `Errno::EINVAL`. To take it, change these in one commit, as this repository's `inputs/` has them:
  - in `sources.yml`, the pin `musl`;
  - in `licenses.yml`, the entry `musl-crypt`;
  - in `notices/`, the folder `musl-crypt`, and `musl` if you don't have it. The build of each default glibc Linux ruby fails when `musl-crypt` lacks a copyright line of a file that it compiles.
- An opt-in glibc Linux ruby that `rubies.yml` builds has musl's `crypt` too, compiled into libruby, when your `licenses.yml` lists `musl-crypt` without `opt_in: false` and doesn't list libxcrypt. To switch, take these out in one commit: in `licenses.yml`, the entries `libxcrypt`, `libxcrypt-static`, and `libxcrypt-source`, and the `opt_in: false` of `musl-crypt`; in `sources.yml`, the pin `libxcrypt`; and in `notices/`, the folder `libxcrypt`. The ruby then has no `lib/libcrypt.so.2`, and takes only the kinds of salt that the default one takes. A caller whose map lists libxcrypt builds as before.
- The build of each glibc Linux ruby in `rubies.yml` shows what `String#crypt` gives for a salt of each of those formats, and fails when it is any other hash.

### Changed

- `File.lchmod` raises `NotImplementedError` in the default `aarch64-linux` ruby that `rubies.yml` builds, as in the opt-in one and in both `x86_64-linux` rubies. It worked there alone, because that ruby is linked against glibc 2.39 and the others against glibc 2.28, whose `lchmod` always fails.
- The check of `rubies.yml` compares a platform's default and opt-in rubies, and fails when an example of ruby/spec runs in one of them alone, or one alone implements a method. It names each. Before, a default ruby could lack what the opt-in one has with every check passing, as `String#crypt` was in outfit-rb/builds v0.5.4's rubies for glibc Linux. Your glibc Linux rubies of Ruby 4.1 fail the check until your default ones have musl's `crypt`. In the commit that moves your pin to this release, add to the folder that you give as `pins`, as this repository's `inputs/` has them:
  - in `sources.yml`, the pin `musl`;
  - in `licenses.yml`, the entry `musl-crypt`;
  - in `notices/`, the folders `musl-crypt` and `musl`.

## [1.1.0] - 2026-12-25

### Added

- `docs.yml` takes `page`, the path of a Markdown page in your repository that it writes whole: everything that the rubies of your `releases` repository may fail, skip, or lack, for each platform, with its reason and the evidence. The page is the newest release's, from `tasks/ruby_spec/exceptions.yml` of the outfit-rb/build-tools that built it, or from the lists in `tasks/ruby_spec/failing/` for a release made before that file. The regions between `<!-- ruby-spec-examples: NAME -->` and `<!-- /ruby-spec-examples: NAME -->` go on having the examples of ruby/spec.

## [1.0.0] - 2026-12-25

### Added

- Version 1.0.0: from this release on, each breaking change to what a caller relies on, as the top of this file lists it, raises the major version, and `pins.yml` moves your pin of this repository to each later 1.x release. 1.0.0 breaks nothing that 0.23 had. The `pins.yml` of a 0.x release doesn't move your pin to 1.0.0, and its runs fail until you do: write the commit of `v1.0.0` in each `uses:` line that calls a workflow of this repository, and in each `ref` that gives this repository's commit.

### Fixed

- The macOS and glibc Linux opt-in rubies compile a gem's C extension in a folder whose path has a space. Before, `gem install` stopped at the first check of the gem's `extconf.rb`. The build of each desktop ruby fails unless a C extension compiles against the ruby in such a folder and loads there.
- A ruby in `rubies.yml` whose build or whose ruby/spec check hangs now fails as any other ruby that can't build or pass does: with `report-failures`, your release has every other platform's rubies, and `ruby-issues.yml` files the issue. Before, GitHub canceled the job at its limit, and your run released nothing. The build has 70 minutes and the check 40, or 150 and 70 on Windows.

## [0.23.5] - 2026-12-25

### Changed

- `pins.yml` and `ruby-watch.yml` find a release of Ruby as soon as its tarball can be downloaded and Ruby's maintainers have listed it for [ruby-lang.org](https://www.ruby-lang.org/en/downloads/releases/), instead of waiting up to an hour or more for the index on cache.ruby-lang.org. When a release is listed before its tarball can be downloaded, the run says that the release is on its way, leaves your pin of Ruby where it is, and moves your other pins. You don't need to change anything.

### Fixed

- A move of your pin of Ruby fails when the tarball's SHA-256 isn't the one that Ruby's maintainers list for the release. Before, `pins.yml` pinned the SHA-256 of whatever it downloaded.

## [0.23.4] - 2026-12-25

### Fixed

- The license audit no longer fails your rubies when outfit-rb/patches copies a patch that holds another project's code into a new line, such as the 4.2 line of Ruby's patches. A patch that your `licenses.yml` lists under `patches` as `4.1/x.patch` also covers `4.2/x.patch`, and `openssl/3.5/y.patch` covers `openssl/3.6/y.patch`, so you don't need to edit your map. A patch that gives a license or a copyright that the entry doesn't cover still fails the audit.

## [0.23.3] - 2026-12-23

### Fixed

- The notices and SBOM of each macOS, Linux, and Android ruby that `rubies.yml` builds give the Rust standard library's full license, `MIT AND Apache-2.0 WITH LLVM-exception AND (MIT OR Apache-2.0)`, with the license texts of its `compiler_builtins`. Before, they gave `MIT OR Apache-2.0` and left those texts out. A caller that declares its own `pins` needs the same license and notice on its Rust entries in `licenses.yml`.

## [0.23.2] - 2026-12-23

### Added

- `rubies.yml` builds YJIT into the x64 and ARM64 Windows rubies, off until a program turns it on with `--yjit` or `RubyVM::YJIT.enable`, when your pins give a Rust for them. The build of each then fails unless YJIT compiles code in it, and its check runs all of ruby/spec a second time, with every method compiled on its first call. Without the pins, your Windows rubies are as before. To take it, change these in one commit, as this repository's `inputs/` has them, with your `patches` at outfit-rb/patches fdc8b7b or a later commit, which has `4.1/configure-windows-yjit.patch`:
  - in `sources.yml`, the pins `x64-mingw-ucrt` and `aarch64-mingw-ucrt` under `ruby-build`, `rust`, `platforms`;
  - in `licenses.yml`, the entries `rust-std-windows` and `libunwind-windows`, and `bcryptprimitives` in `system_libraries`;
  - in `notices/`, the folder `compiler-builtins`.

## [0.23.1] - 2026-12-23

### Fixed

- `pins.yml` moves a pin whose upstream has an entry of the license map that your `licenses.yml` lacks, and rewrites the entries you have. Before, the move failed. A release of this repository can add such an entry for code that your rubies don't hold until you change your pins.

## [0.23.0] - 2026-12-23

### Changed

- **Breaking:** the build of each Windows ruby in `rubies.yml` fails unless an extension compiled with 64-bit String and Array lengths (`-DSIZEOF_RB_LEN_T=8`), as rake-compiler-dock compiles gems for Ruby 4.1 on Windows, gets right lengths in the ruby. The build of every ruby fails unless Ruby's headers alone give a program that embeds the ruby an `rb_len_t` as wide as a pointer. A caller's `patches` needs outfit-rb/patches at 73e1ebf or a later commit, whose Windows series make those lengths 64 bits; at an earlier commit the Windows rubies fail. With it, tell the people who use your Windows rubies that extensions, and programs that embed Ruby, compiled against an earlier one of Ruby 4.1 have to be compiled again: Ruby loads them with no error, and they read wrong lengths and indices.

### Fixed

- `pins.yml` tries a release of Ruby that it holds back after a reverted move again once your submodule of outfit-rb/patches or your pin of outfit-rb/build-tools differs from the one the move was built with, and `ruby-watch.yml` starts your pin watch for that release again. Before, the hold lasted until Ruby published a newer release. A release that fails again is held again, with a new issue.
- The watches of `pins.yml`, `vulnerabilities.yml`, and `ruby-watch.yml` report a host name they can't look up as they report any other request that failed, and `pins.yml` still moves your other pins. Before, the failed lookup ended the watch, and `pins.yml` moved no pin of your `inputs/`.
- `rubies.yml` applies a patch that has a `diff --git` header, as `git diff` writes one. git skipped such a patch without an error, so the ruby was built without its change.
- In the iOS ruby that `rubies.yml` builds, `Dir.getwd`, `Dir.pwd`, and `Pathname.getwd` work after a `Process.spawn` or `Kernel#system` given `chdir:`. Before, the next of those calls could end the process with `[BUG] Segmentation fault`. A caller that gives `rubies.yml` its own `patches` gets both fixes once its submodule of outfit-rb/patches has them.

## [0.22.14] - 2026-12-22

### Changed

- The lists in `tasks/ruby_spec/failing/`, whose examples of ruby/spec `docs.yml` copies into your pages, say what each example meets on its platform, not how the checks of `rubies.yml` run, and set code as code.

## [0.22.13] - 2026-12-22

### Added

- `ruby-watch.yml`, a reusable workflow that starts your pin watch, the workflow of yours that calls `pins.yml`, when Ruby publishes a release newer than your pin of Ruby. Call it with `contents: read` and `actions: write`, on the events and schedule you choose, so that the pin doesn't wait for your pin watch's daily run.

### Fixed

- A compiler that crashes once as `rubies.yml` compiles GMP's tests for an opt-in ruby no longer fails the ruby: the build compiles the file again, and the run shows a warning that it did. A test of GMP's that fails still fails the ruby the first time, as do a compile error and a compiler that crashes every time.
- The iOS ruby that `rubies.yml` builds has Ruby's `expect` library again, so `require "expect"` gives you `IO#expect`. `require "pty"` still raises `LoadError`, since pty needs `fork`. The library was left out with pty in 0.21.0.
- The iOS check of `rubies.yml` fails when a spec file, or an `after :all` hook, raises an unmet expectation, a `SystemCallError`, or an `IOError` after an example whose `spawn` or `system` iOS refused. It counted the error as a skipped example, and passed.
- The iOS check of `rubies.yml` tries a launch again, three times in all, when the Simulator never starts its app, where it failed the ruby and held the release.

## [0.22.12] - 2026-12-22

### Added

- `rubies.yml` takes `proven`, `false` by default. With `true`, each job succeeds on a Linux runner with its steps skipped, for a commit whose rubies an earlier run of the caller's built and checked from the same files. No ruby builds, no job waits for a macOS, Windows, or ARM runner, and setdef/Cutter still counts every job as passed.

## [0.22.11] - 2026-12-22

### Fixed

- The iOS check of `rubies.yml` no longer holds a release for a new example of ruby/spec that fails because iOS refuses the program it starts with `Process.spawn`, `Kernel#system`, or `exec`. It counts as skipped, as one that starts it with backticks does, and `ruby-issues.yml` keeps it in the lists' issue. An example that raises anything but an unmet expectation, a `SystemCallError`, or an `IOError` still fails the check, whether or not it started a program.

## [0.22.10] - 2026-12-22

### Added

- The check of the macOS ruby in `rubies.yml` has a reason, with its evidence, in `tasks/ruby_spec/failing/macos.yml` for each example of ruby/spec that the ruby skips, as the other platforms' checks have.

## [0.22.9] - 2026-12-22

### Added

- The opt-in rubies of aarch64-linux, aarch64-linux-musl, and aarch64-mingw-ucrt that `rubies.yml` builds can hold GMP 6.3.0, as those of x86_64-linux, x86_64-linux-musl, arm64-darwin, and x64-mingw-ucrt do. A caller's build holds it where its `licenses.yml` lists GMP for that ruby: add each platform to the `platforms` of its `gmp` (both Linux platforms), `gmp-windows` (aarch64-mingw-ucrt), and `gmp-source` entries, and for aarch64-mingw-ucrt add MSYS2's `msys/x86_64` `m4` to that platform's `msys2` packages in its `sources.yml`. A caller whose map doesn't list GMP for a ruby builds it as before.

## [0.22.8] - 2026-12-22

### Added

- The checks of the Linux and Windows rubies in `rubies.yml` count the examples of ruby/spec that skip themselves, `tasks/ruby_spec/failing/` gives each of them a reason, with its evidence, and `ruby-issues.yml`'s issue of those lists holds each one that no list gives a reason for.

## [0.22.7] - 2026-12-22

### Added

- `docs.yml` fills each region of a Markdown page between `<!-- ruby-spec-examples: NAME -->` and `<!-- /ruby-spec-examples: NAME -->` with the examples of ruby/spec in `tasks/ruby_spec/failing/NAME.yml` of the outfit-rb/build-tools that built the newest release, with their reasons and evidence. A release built with a version that has no such lists leaves the regions as they are.

## [0.22.6] - 2026-12-22

### Fixed

- The build of an app that depends on `OutfittedRuby.aar` of the Android ruby that `rubies.yml` builds, and has a `minSdkVersion` below 34 (Android 14), fails with an error of Android's Gradle plugin that gives 34. Before, the build passed, and on Android 13 the ruby didn't load. The Gradle plugin also added the permissions `READ_PHONE_STATE`, `READ_EXTERNAL_STORAGE`, and `WRITE_EXTERNAL_STORAGE` to each app that depended on the AAR, and no longer does. An app that copies the AAR's libraries into its folders builds with any `minSdkVersion`, as before.

## [0.22.5] - 2026-12-22

### Added

- `ruby-issues.yml`'s issue of the lists in `tasks/ruby_spec/failing/` holds each example of ruby/spec that a phone's ruby skipped and no list gives a reason for, too.
- The iOS and Android checks of `rubies.yml` count the examples of ruby/spec that skip themselves, and `tasks/ruby_spec/failing/` gives each of them a reason of its own, with its evidence: 565 on iOS, most of which start a second Ruby, which no app on an iPhone can do, and 8 on Android. Before, no list named them.
- The iOS check fails a ruby whose hashes are the same in two launches of its app, which ruby/spec's own examples of CVE-2011-4815 can't check there, since they start a second Ruby.

### Changed

- The iOS check runs the six spec files it left out: those of `Process.daemon`, `Etc.getgrgid`, `Etc.getpwuid`, `Etc::Group`, `Etc::Passwd`, and `IO#expect`.
- In the iOS check, no example can start a program of the Mac's, as no app on an iPhone can. Examples of backticks and `IO.popen` that passed by the Mac's shell count as skipped, and are listed.

### Fixed

- A ruby that holds GMP still builds while ftp.gnu.org is down, for a caller whose `gmp` pin lists mirrors: the build, the ruby's source bundle, and the check of a moved pin try each mirror in turn, checked against the pin's SHA-256, and `pins.yml` moves the mirrors with the pin. Add `mirrors: [https://mirrors.kernel.org/gnu/gmp/gmp-6.3.0.tar.xz]` to the `gmp` pin in your `sources.yml`.

## [0.22.4] - 2026-12-22

### Added

- `ruby-issues.yml` keeps an issue in the calling repository of each example of ruby/spec that a ruby passed though `tasks/ruby_spec/failing/` lists it as failing, or that ruby/spec no longer has, as each run's checks find them, and closes it once a release's checks find none.

## [0.22.3] - 2026-12-22

### Fixed

- The check of `rubies.yml` again passes a ruby that passes an example of ruby/spec listed as one its platform's ruby may fail, or whose ruby/spec no longer has that example, and gives a warning. In 0.22.2 it failed such a ruby, so a new release of Ruby whose ruby/spec fixes, renames, or removes a listed example couldn't be released until the list changed here.

## [0.22.2] - 2026-12-22

### Changed

- The check of `rubies.yml` fails a ruby that passes an example of ruby/spec listed as one its platform's ruby may fail, where it gave a warning. The lists are in `tasks/ruby_spec/failing/`. A caller whose `patches` fix a listed example gets a passing check again with the release of this repository that takes the example off its list.

## [0.22.1] - 2026-12-22

### Added

- The opt-in rubies of iOS and Android that `rubies.yml` builds hold GMP 6.3.0, which their Ruby calls for Integer arithmetic on large numbers, and `Integer::GMP_VERSION` holds its version. An app takes GMP with the steps that embed the ruby. On Android, `OutfittedRuby.aar` holds `libgmp.so` for each ABI, beside `libruby.so`, which loads it in the app and in each program the app starts. On iOS, each slice holds `lib/libgmp.dylib`, and its `outfit.links` lists it, after Ruby's library, as the framework `OutfittedRubyGMP`; an app that embeds the opt-in ruby without that framework ends as it starts. Each ruby carries GMP's source and how to replace the library in `notices/sources/gmp/`, and a release publishes the same as `ruby-VERSION.ios_optin.sources.tar.gz` and `ruby-VERSION.android_optin.sources.tar.gz`. Each such opt-in ruby is built apart from its default ruby and checked with ruby/spec, which about doubles the time of its job. A caller's build holds GMP in a phone's opt-in ruby only where its `licenses.yml` lists GMP for that ruby, as this repository's `gmp-ios`, `gmp-android`, and `gmp-source` entries and its `gmp` signature do, with the `gmp` pin, `notices/gmp/`, and texts that GMP on the desktops needs; a caller whose map doesn't list GMP for a phone builds that phone's rubies as before.
- The check of the iOS and Android rubies in `rubies.yml` fails a ruby whose arithmetic on Integers of up to 10,000 64-bit words is wrong, or whose Ruby doesn't use GMP exactly where the license map has the ruby hold it.

### Fixed

- The SBOMs of the iOS and Android rubies relate each compiled file to the library of its own slice or ABI. Before, a file of one slice could depend on the other slice's `OutfittedRuby`, and a file of one ABI on the other ABI's `libruby.so`.

## [0.22.0] - 2026-12-22

### Removed

- **Breaking:** support for Android 8.0 to 13 (API levels 26 to 33) in the Android ruby that `rubies.yml` builds. The ruby needs Android 14 (API level 34) or later, the oldest Android that Google still gave security updates on 2026-12-16, so an app that supports Android 8.0 to 13 can't take it.

### Changed

- **Breaking:** the Android check of `rubies.yml` runs ruby/spec on the Android ruby twice, in an app on an emulator of Android 14 (API level 34) and then of Android 17 (API level 37), where it ran on Android 17 only. The check fails the Android job when ruby/spec fails on either, so a caller's build that passed before can fail until the caller's `patches` fix what fails on Android 14. The report and the errors give the API level.

## [0.21.0] - 2026-12-16

### Removed

- `Process.fork`, `Kernel#fork`, `Process._fork`, and `Process.daemon`, and the `pty` and `expect` libraries, from the iOS ruby that `rubies.yml` builds. An app on an iPhone gets `EPERM` from `fork`, so the iOS ruby no longer offers what no app can call: `Process.respond_to?(:fork)` is false, as it is on other systems without fork, and `require "pty"` raises `LoadError`. Before, the iOS ruby defined them, and ruby/spec's examples that run only where `fork` exists ran in the Simulator, where `fork` works, and passed.

### Changed

- In the iOS ruby, `Process.spawn` raises `Errno::EPERM`, and `Kernel#system` returns `nil`, as an app on an iPhone fails to start a program. Backticks and `IO.popen` run their command through the C library's `popen`, and `IO#pid` of their stream is `nil`.

## [0.20.2] - 2026-12-16

### Fixed

- The iOS check of `rubies.yml` expects the iOS ruby to pass four examples of ruby/spec that it listed as failures: `File.grpowned?`, `File::Stat#grpowned?`, and `FileTest.grpowned?` with a group other than the process's primary group, and `Process.euid=` given the name of the process's user. An app on an iPhone runs as `mobile`, which its `/etc/passwd` lists, and the examples pass there. An app in the iOS Simulator reads the Mac's `/etc/passwd`, which doesn't list the user of the app's process, so `getgroups` failed with EINVAL and the examples failed. The check's app now answers for `mobile` where the Simulator has no user for the process, so the examples pass without a change to the ruby.

## [0.20.1] - 2026-12-16

### Changed

- The Android check of `rubies.yml` runs ruby/spec on Android 17 (API level 37) only, as it did before 0.20.0, which ran it on Android 8.0 (API level 26) first. The Android job of a caller's build no longer fails on what fails on Android 8.0.

## [0.20.0] - 2026-12-16

### Changed

- **Breaking:** the Android check of `rubies.yml` runs ruby/spec on the Android ruby twice, in an app on an emulator of Android 8.0 (API level 26), the oldest Android that the docs say the ruby supports, and then on Android 17 (API level 37), where it ran on Android 17 only. The check fails the Android job when ruby/spec fails on either, so a caller's build that passed before can fail until the caller's `patches` fix what fails on Android 8.0. The report and the errors name the API level.

## [0.19.11] - 2026-12-16

### Fixed

- An Android app that calls `Dir.for_fd` with the descriptor of a `Dir` no longer ends its process. The second `Dir` shares the descriptor, and each `Dir#close` closes it once: the first returns, and the second raises `Errno::EBADF`, as on Ruby's own builds for Linux, macOS, and Windows. Before, bionic's fdsan ended the app at `Dir.for_fd`, and at the second close.

## [0.19.10] - 2026-12-16

### Fixed

- The Android ruby's `$LOAD_PATH` and `RbConfig` hold the ruby's folders under one path when an app gives its files folder as Android gives it, `/data/user/0/PACKAGE/files`, a link to `/data/data/PACKAGE/files`, so `RbConfig::CONFIG["sitelibdir"]` is in `$LOAD_PATH`. Before, `$LOAD_PATH` held the first path and `RbConfig` the second. Ruby resolves the links in the folder of the path that the app sets as `ruby_embed_libruby_path`, with outfit-rb/patches' `4.1/ruby-embed-libruby-path.patch`, which this repository's `patches` submodule includes. The Android ruby/spec check expects the two examples that compare them to pass, so a caller that declares `patches` needs that patch in its submodule of outfit-rb/patches, where `pins.yml` puts it with its next move of the submodule.

## [0.19.9] - 2026-12-16

### Fixed

- `pins.yml` moves the pins of a caller whose `inputs/sources.yml` pins no `gmp`, such as outfit-rb/builds-dev's. 0.19.2 through 0.19.8 failed every such run with "inputs/sources.yml has no gmp", so it moved none of the caller's pins, its pin of build-tools included. The watch leaves out each upstream whose pins the caller lacks, and moves the pins the caller has. This repository's own pin watch still fails on a pin it lacks.
- `vulnerabilities.yml` asks nothing about an upstream whose pins a published release lacks, where it failed on such a release with "inputs/sources.yml has no" and the pin's name, and so closed none of its issues.

## [0.19.8] - 2026-12-16

### Fixed

- `rubies.yml`'s Android check fails an Android ruby whose forked child runs the process's exit handlers when it ends with `exit`. In an app on a phone, Android's framework can abort such a child: the child of `fork { exit 3 }` aborted in an app on a phone, while ruby/spec's examples of `fork { exit 42 }` passed in the emulator's app. The check's app ends such a child with exit status 134, so the emulator fails that ruby as well.

## [0.19.7] - 2026-12-16

### Fixed

- The license audit of every ruby that `rubies.yml` builds finds the name of a copyleft license that wraps across lines, such as "GNU General Public" at the end of one line and "License" at the start of the next, after the comment leader (` * `, `# `, `// `, and the like) that line begins with. It finds the GNU GPL, LGPL, and AGPL, the Eclipse, Mozilla, and European Union Public Licenses, and the CDDL this way, and a blank line still ends a name. A file whose text gives such a license's name across lines, and that no component owns, fails the audit as a file whose text gives it on one line does, so a caller's build that passed before can fail until the caller's `licenses.yml` accounts for the file.

## [0.19.6] - 2026-12-16

### Fixed

- `vulnerabilities.yml` runs to the end. 0.16.0 through 0.19.5 failed every run with "cannot load such file -- .../patches/lib/series (LoadError)", so no issue for a known vulnerability in a published ruby opened, updated, or closed. The workflow now checks out outfit-rb/patches with this repository, as `rubies.yml` does.

## [0.19.5] - 2026-12-16

### Fixed

- `rubies.yml` builds the musl Linux rubies of a caller whose `inputs/sources.yml` pins no `m4` under `alpine-packages`. 0.19.2 through 0.19.4 failed those builds with "pins no version of m4 under alpine-packages". The build installs `m4` only where the pins have it, so a caller needs the pin only for the GMP in its x86_64-linux-musl opt-in ruby.

## [0.19.4] - 2026-12-14

### Changed

- The iOS check of `rubies.yml` clicks Allow in macOS's local network prompt for the check's app only where `CI` is set. Run on a person's Mac, it leaves the prompt to the person at it.

## [0.19.3] - 2026-12-14

### Changed

- The iOS check of `rubies.yml` runs again the 43 examples of ruby/spec's `library` that look up the host name of a loopback address, which 0.19.1 left out. While the check runs, it clicks Allow in macOS's prompt that asks whether the check's app may use the local network: on GitHub's macOS runners, until someone answered it, each such lookup in the Simulator took 35 seconds.

## [0.19.2] - 2026-12-14

### Added

- The opt-in rubies of x86_64-linux, x86_64-linux-musl, arm64-darwin, and x64-mingw-ucrt that `rubies.yml` builds hold GMP 6.3.0, which their Ruby calls for Integer arithmetic on large numbers, and `Integer::GMP_VERSION` holds its version. GMP is `LGPL-3.0-or-later OR GPL-2.0-or-later`, so each ruby holds it as a library of its own beside Ruby's (`lib/libgmp.so.10`, `lib/libgmp.10.dylib`, or `bin/libgmp-10.dll`), and carries GMP's source and how to replace the library in `notices/sources/gmp/`, which the release's `sources.tar.gz` for the ruby holds too. Each such opt-in ruby is built apart from its default ruby, and the build fails unless its Ruby uses GMP. A caller's build holds GMP in an opt-in ruby only where its `licenses.yml` lists GMP for that ruby, as this repository's `gmp`, `gmp-macos`, `gmp-windows`, and `gmp-source` entries and its `gmp` signature do, with a `gmp` pin in its `sources.yml`, `notices/gmp/`, texts for `LGPL-3.0-or-later` and `GPL-2.0-or-later` under `texts`, and, for x64-mingw-ucrt, MSYS2's `m4` among its `msys2` packages, and for x86_64-linux-musl an `m4` under `alpine-packages`; a caller whose map doesn't list GMP builds its rubies as before.

## [0.19.1] - 2026-12-13

### Changed

- The iOS check of `rubies.yml` leaves out the 43 examples of ruby/spec's `library` that look up the host name of a loopback address, such as those of `Socket.getnameinfo` and `Socket::IPSocket#addr` with reverse lookups. On some of GitHub's macOS runners, each such lookup in the Simulator took 35 seconds, and the launch of `library` ran out of time without results.

## [0.19.0] - 2026-12-13

### Changed

- **Breaking:** the files of a release that `rubies.yml` makes hold a ruby's bundle of sources as `ruby-VERSION.WORD.sources.tar.gz`, which `ruby-VERSION.WORD.lgpl-sources.tar.gz` named before, and the bundle's top folder is `ruby-WORD-sources`, not `ruby-WORD-lgpl-sources`. The bundle holds the source of code under other licenses than the LGPL too, such as the files of Ruby's source under `GPL-1.0-or-later OR Artistic-1.0-Perl` in each Windows ruby. The notices and SBOM of each ruby give the new name. A caller or a reader that downloads the bundle by its old name has to use the new one, and a caller's docs that name the old one change, as `docs.yml` changes them when its docs show the newest release.

## [0.18.0] - 2026-12-13

### Changed

- **Breaking:** the build of each macOS, Linux, and Windows ruby in `rubies.yml` runs the ruby's `bin/ruby` three times, with `SSL_CERT_FILE` set, with `SSL_CERT_DIR` set, and with neither, and the iOS and Android checks run the same in the app before ruby/spec. Each fails unless the ruby's OpenSSL trusts by default the file or folder that the variable names, or else, on every platform but iOS and Windows, the first of the computer's CA certificate files that the process can read, or else the ruby's own file. The iOS check also fails when the app trusts a certificate of the computer's files that the ruby's file lacks, since an app in the Simulator can read the Mac's files and an app on an iPhone can't. A caller's `patches` needs outfit-rb/patches at 15d4018 or a later commit, whose series follow that order; at an earlier commit the musl Linux, Android, iOS, and Windows rubies fail.
- With outfit-rb/patches at 15d4018 or a later commit, the rubies that `rubies.yml` builds hold jdx/ruby's code where they held rv-ruby's: its lookup of CA certificates in the musl Linux and Android rubies' `openssl.rb` and openssl extension, and its fallback on the ruby's CA certificates in the iOS and Windows rubies' `openssl.rb`. A caller's `licenses.yml` lists it as this repository's does, in `jdx-ruby-certificates` for macOS, Linux, and Android and in `jdx-ruby-bundled-cert-file` for iOS and Windows, with no `rv-ruby-certificates`, and its `notices/` needs no `rv-ruby/`.

## [0.17.8] - 2026-12-13

### Added

- Each Windows ruby that `rubies.yml` builds carries, in `notices/sources/ruby/`, the files of the Ruby source whose code it holds under `GPL-1.0-or-later OR Artistic-1.0-Perl`, `win32/win32.c` and `include/ruby/win32.h`, as the Ruby source holds them, and its notices and SBOM list them. The release's files hold the same files in a `lgpl-sources.tar.gz` for each Windows ruby. The license audit finds such code by the license of a part in the `legal` of the caller's `licenses.yml`, as this repository's `ruby` entry lists it, so a caller declares nothing new, and fails a ruby that holds such code without those files as the Ruby source holds them, or whose build applied a patch of the caller's `patches` that changes one of them.
- The notices and SBOM of each Windows ruby that `rubies.yml` builds list the bundled gem win32ole under `(Ruby OR BSD-2-Clause) AND (GPL-1.0-or-later OR Artistic-1.0-Perl)`, since its `ext/win32ole/win32ole.c` is under the terms of the Perl code it was ported from, and the ruby carries the gem's `.gem` as the Ruby source bundles it, in `notices/sources/ruby/gems/`, which the release's `lgpl-sources.tar.gz` holds too. A caller's `pins` declares it, as this repository's do: the entry `win32ole` under `gems` in `licenses.yml`, with the platforms whose rubies hold the gem in its `platforms`. A gem there under a license that asks the ruby to carry its source fails the audit of a ruby that holds the gem without its `.gem`.

## [0.17.7] - 2026-12-13

### Changed

- The iOS check of `rubies.yml` fails the platform's job when a launch of ruby/spec's `library` runs out of time and ends without results, as it does for every other directory, where 0.17.5 reported such a launch as a warning. The error still gives the example that was starting and the innermost frames of the app's thread that runs Ruby.

## [0.17.6] - 2026-12-13

### Fixed

- The iOS check of `rubies.yml` no longer fails the platform's job when the app that ruby/spec runs in ends just as the check's wait for a launch runs out. The check judges the launch by what it left, as it does when it ends the app itself.

## [0.17.5] - 2026-12-13

### Changed

- The iOS check of `rubies.yml` reports a launch of ruby/spec's `library` that runs out of time and ends without results as a warning, which cites outfit-rb/build-tools#76 and gives what the launch left, and the platform's job no longer fails on it. A failure in the results of `library`, and every other directory, still fails the job.

## [0.17.4] - 2026-12-13

### Changed

- When a launch of the app that the iOS check of `rubies.yml` runs ruby/spec in doesn't finish, the check's report of the directory gives the description of the example that was starting, and the innermost frames of the app's thread that runs Ruby, as macOS's `sample` found them before the check ended the app.

## [0.17.3] - 2026-12-13

### Changed

- The license audit's violation for a file that names a copyleft license and that no component owns says that no component owns it.

## [0.17.2] - 2026-12-13

### Changed

- The license audit of a ruby for Android adds what `unzip` printed to its error when it can't list or read the ruby's `.aar`.

## [0.17.1] - 2026-12-13

### Added

- The license audit of every ruby that `rubies.yml` builds passes a path that the `LEGAL` of the Ruby source lists and the `legal` of the caller's `licenses.yml` doesn't list, when its terms in `LEGAL` are those of a path that `legal` lists under one license, and the license policy allows that license in every ruby; the build prints the path for a person to map. Two paths' terms are the same when their words are, apart from whitespace, the name a sentence of `LEGAL` gives the code of the paths it follows (as in "Thor is under the following license."), a link's label, and, where the terms are a section at the end of `LEGAL`, whether they refer to the section or quote it, and the copyright lines over it. Terms that refer to a section count only when the entry of the caller's `licenses.yml` whose `legal` lists the code pins the section's words in `legal_sections`, as this repository's entry `ruby` does. Each file of a ruby that is a copy, byte for byte, of a file under that path in the Ruby source has that license in the ruby's SBOM.
- The license audit of every ruby that `rubies.yml` builds passes a path that the `legal` of the caller's `licenses.yml` lists and `LEGAL` no longer lists, once the Ruby source no longer holds a file at that path, as when Ruby moves code to another path; the build prints the path for a person to remove. While the Ruby source holds a file there, the audit fails, as before.
- The default ruby that `rubies.yml` builds for a platform leaves out each file that is a copy of a file under a path that `LEGAL` lists, and the `legal` of the caller's `licenses.yml` doesn't list, under the terms of a path it lists under a license that the license policy allows only in the opt-in ruby, and lists the files it left out in `notices/OPT-IN-ONLY.txt`; the platform's opt-in ruby holds them. A file under that path that no file of the ruby is a copy of may be compiled into another file, which no build can leave out, so the default ruby's license audit fails.
- `ruby-issues.yml` keeps one issue in the calling repository, "Map the code Ruby's LEGAL lists anew", that lists the paths of `LEGAL` that the builds of the calling run placed by themselves: each path that `LEGAL` lists under the terms of a path that the `legal` of the caller's `licenses.yml` lists, for a person to name in `legal` the files of each ruby its code reaches, and each path that `legal` lists and `LEGAL` and the Ruby source no longer hold, for a person to remove. It opens the issue, updates its list while it is open, and closes it once a release published by the calling run was built with nothing to map. Each build job of `rubies.yml` uploads the paths it found as the artifact `legal-PLATFORM`.

### Changed

- The license audit of every ruby that `rubies.yml` builds fails with one violation, `the audit can't read Ruby's LEGAL`, when the `LEGAL` of the Ruby source the ruby is built from lists no path in brackets, lists paths with no terms after them, or gives terms that refer to a section at its end that it doesn't have, rather than with a violation for each path of the caller's `licenses.yml` that it no longer finds.

## [0.17.0] - 2026-12-13

### Added

- The notices and SBOM of the iOS ruby that `rubies.yml` builds list the code that Outfit's build took from xord/cruby, under MIT, with xord/cruby's license text: the guard that outfit-rb/patches' `4.1/vm-dump-without-system.patch` adapted, which has Ruby's report of a crash call `system()` only where the C library has it, and the stub `sys/vnode.h` that the build compiles Ruby's `dir.c` against, both in the library of `OutfittedRuby.framework`. A caller's `pins` declares it, as this repository's do: the entry `xord-cruby` in `licenses.yml`, with xord/cruby's `LICENSE` in `notices/xord-cruby/`.

### Changed

- **Breaking:** the license audit of every ruby that `rubies.yml` builds fails when a file under this repository's `tasks/ruby_builder/` holds another project's code, between `SPDX-SnippetBegin` and `SPDX-SnippetEnd`, unless an entry of the caller's `licenses.yml` lists that file in its `build_files`; and, for a ruby of a platform the entry lists, unless the entry that the ruby holds lists it under the snippet's license, with notices that carry each of the snippet's copyright lines. The only such file is `tasks/ruby_builder/ios_cross_build.rb`, which a caller's `licenses.yml` lists in the `build_files` of its entry `xord-cruby`, as this repository's does.
- **Breaking:** the license audit of the iOS ruby that `rubies.yml` builds fails unless an entry of the caller's `licenses.yml` that the ruby holds lists outfit-rb/patches' `4.1/vm-dump-without-system.patch` in its `patches`, under MIT, with notices that carry the line `2014 xord.org`. A caller whose `patches` submodule holds that patch lists it in its entry `xord-cruby`, as this repository's `licenses.yml` does.

## [0.16.3] - 2026-12-13

### Added

- `docs.yml`, a reusable workflow that keeps the Markdown files in the calling repository's `folders` showing the newest releases of two repositories of rubies, `releases`, whose rubies are of Ruby's releases, and `master`, whose rubies are of Ruby's master: the version of Ruby in each file name a release publishes and in a `mise.toml`'s `ruby = "VERSION"`, the tag in each URL of a release's file, and what the rubies print in examples (`ruby -v`, `RUBY_VERSION` in a `console` block, OpenSSL's version, and the folder of Ruby's standard library in a path), read from the archives of the newest release that holds every ruby the docs name. It pushes the change to the caller's trunk with the run's token, which needs `contents: write`, and gives `pushed` as `true` when it pushed, for the caller to start whatever builds its docs. A file name whose version of Ruby ends in `-dev` is `master`'s. A run whose docs already hold the newest release's tag in every URL of that repository's files downloads nothing.

## [0.16.2] - 2026-12-13

### Fixed

- A Ruby that an Android app starts through the Android ruby's program loads Ruby's library, RubyGems, and the extensions from the ruby's `lib/ruby` when started from inside the ruby's `bin/` as `./ruby`, through a link to `bin/ruby` in another folder, or as a `#!` script's interpreter, as it does when started by the path of `bin/ruby` or through `PATH`. Ruby took its prefix from the path the program was executed by, whatever that path was. With outfit-rb/patches' `4.1/ruby-executed-path-prefix.patch`, which replaces `4.1/main-android-executed-path.patch` in this repository's `patches` submodule, Ruby takes it from a path the program was started by only when the prefix from `libruby.so` contains none of Ruby's library, and follows that path through each link to the one beside the library. The glibc and musl Linux rubies take the same patch, and keep their prefix, since their library sits under the prefix from `libruby`.

## [0.16.1] - 2026-12-13

### Fixed

- The SBOM of each macOS and glibc Linux ruby that `rubies.yml` builds gives its `lib/libcrypto.a` jdx/ruby's BSD-2-Clause beside OpenSSL's Apache-2.0, since the OpenSSL compiled into that file holds the lookup of CA certificates that outfit-rb/patches' `openssl/3.5/system-default-cert-paths.patch` adapted from jdx/ruby. A caller's `licenses.yml` lists `"{prefix}lib/libcrypto.a"` among the `embedded` files of its entry `jdx-ruby-certificates`, as this repository's does.

## [0.16.0] - 2026-12-13

### Changed

- **Breaking:** the license audit of every ruby that `rubies.yml` builds fails when a patch of the platform's series holds another project's code, between `SPDX-SnippetBegin` and `SPDX-SnippetEnd`, unless an entry of the caller's `licenses.yml` that the ruby holds lists that patch, by its path in outfit-rb/patches, in its `patches`, under the snippet's license, with notices that carry each of the snippet's copyright lines. A caller's `licenses.yml` lists the `patches` of its entries `jdx-ruby-certificates` and `rv-ruby-certificates` as this repository's does, and maps the code of any other patch of its own that holds a snippet.

## [0.15.4] - 2026-12-13

### Added

- The notices and SBOM of the iOS, Android, musl Linux, and Windows rubies that `rubies.yml` builds list the code that outfit-rb/patches' `4.1/openssl-bundled-cert-file.patch`, `4.1/openssl-windows-bundled-cert-file.patch`, and `openssl/3.5/portable-ruby-ssl-cert-file.patch` adapted from rv-ruby, under BSD-2-Clause, with rv-ruby's copyright notice: the line of `openssl.rb` that sets `PORTABLE_RUBY_SSL_CERT_FILE`, and OpenSSL's reading of its default CA certificate file from that variable, in the openssl extension and in `libcrypto.a`. A caller's `pins` declares it, as this repository's do: the entry `rv-ruby-certificates` in `licenses.yml`, with rv-ruby's `LICENSE.txt` in `notices/rv-ruby/`.

## [0.15.3] - 2026-12-13

### Fixed

- A Ruby that an Android app starts through the Android ruby's program, by a link to `librubyexe.so` such as the ruby's `bin/ruby`, loads Ruby's library, RubyGems, and the extensions from the ruby's `lib/ruby`, as the app's embedded Ruby does. The program took its prefix from the app's folder of native libraries, and found none of them; it takes it from the path of the link, with outfit-rb/patches' `4.1/main-android-executed-path.patch`, which this repository's `patches` submodule includes. The Android ruby/spec check expects the examples that start a Ruby to pass, so a caller that declares `patches` needs that patch in its submodule of outfit-rb/patches, where `pins.yml` puts it with its next move of the submodule.

## [0.15.2] - 2026-12-13

### Added

- `rubies.yml` checks the iOS ruby and the Android ruby with all of ruby/spec before a release holds them, as it checks every other platform's ruby: each in an app built from the ruby, the iOS ruby on the iOS Simulator of the runtime that the pinned Xcode brings, and the Android ruby on Android's emulator of Android 17 for x86_64. An example that fails there without a reason in the check's list fails the platform's job, and with `report-failures` leaves that platform's ruby out of the release, as on the other platforms. The iOS job takes some 5 minutes longer, and the Android job some 2 minutes once the download cache holds the emulator, its system image, and the SDK's tools, about 1.5 GB, which the Android job's first run downloads. A caller declares nothing new: what runs the check is pinned in outfit-rb/build-tools, not in a caller's `pins`.

## [0.15.1] - 2026-12-12

### Fixed

- Each ruby's SBOM lists, as a package's `licenseInfoFromFiles`, only license identifiers. It listed license exceptions such as `Bison-exception-2.2` and `LLVM-exception` on their own, which the SPDX project's validator, `pyspdxtools`, rejects; every license field of the SBOM is now a valid SPDX expression, and the exceptions stay in the expressions they qualify, after `WITH`.

## [0.15.0] - 2026-12-12

### Removed

- **Breaking:** releases 0.1.0 through 0.14.0, and their tags `v0.1.0` through `v0.14.0`, no longer exist, and the commits they named aren't on the trunk. A caller that pins one of them must pin this release's commit instead, in every `uses:` line and `ref:` that calls this repository's workflows.

## [0.14.2] - 2026-12-12

### Added

- The notices and SBOM of the Android ruby that `rubies.yml` builds list bionic's start files, `crtbegin` and `crtend`, which the NDK links into its libraries and extensions, under BSD-2-Clause. A caller's `pins` declares them, as this repository's do: the entry `bionic-startup` in `licenses.yml`, with their notice in `notices/bionic/`.
- The notices and SBOM of each Linux ruby that `rubies.yml` builds list the C library's start files that the linker puts into its programs, shared libraries, and extensions: glibc's `crt1.o`, `crti.o`, `crtn.o`, and `libc_nonshared.a`, under LGPL-2.1-or-later WITH GCC-exception-2.0-note, in the glibc rubies (in aarch64-linux's opt-in ruby, all but the start code, which `glibc-start-aarch64` lists), and musl's `crt1.o`, `crti.o`, and `crtn.o`, under MIT, in the musl rubies. A caller's `pins` declares them, as this repository's do: the entries `glibc-startup-x86_64`, `glibc-startup-aarch64`, `glibc-startup-aarch64-opt-in`, and `musl-startup` in `licenses.yml`, with musl's `COPYRIGHT` in `notices/musl/` and the exception's text in `notices/licenses/`.

## [0.14.0] - 2026-12-12

### Changed

- **Breaking:** each ruby's `NOTICES.txt` carries the text of every license and exception its SBOM names, and its SBOM gives, as each `LicenseRef-` license's `extractedText` in `hasExtractedLicensingInfos`, that license's full text. A caller's `licenses.yml` gives, as `texts`, the file of its `notices/` that holds the text of each license and exception its components, their `legal` parts, and the gems in a ruby are under, by identifier, or `ruby/LEGAL` for Ruby's `LEGAL`, as this repository's does, with the texts it adds in `notices/licenses/`; the license audit fails a ruby under a license whose text `texts` doesn't give. A component's entry in `NOTICES.txt` names the files of those texts where its folder of notices gave none: for GCC's runtime library, the texts of the GPL and its runtime library exception, where it said none was required.

## [0.13.0] - 2026-12-12

### Changed

- **Breaking:** the license audit of every ruby that `rubies.yml` builds fails unless the `legal` parts of the caller's `licenses.yml` name each path that the `LEGAL` of the Ruby source the ruby is built from lists in brackets, and name no path it doesn't list. Each path is named by a part that gives its license and the files it reaches, or by one that says, as `why`, why no ruby holds it. A caller's `licenses.yml` copies this repository's entry `ruby`, `legal` and all, for the Ruby this repository's pins name, and maps each path a newer Ruby's `LEGAL` adds.

## [0.12.0] - 2026-12-12

### Added

- An entry of a caller's `licenses.yml` may list, as `legal`, the code inside its component that the component's `LEGAL` lists under terms of its own, as Ruby's does: for each, the paths `LEGAL` names it by as `paths`, its SPDX license expression as `license`, the files of a ruby that are wholly that code as `files`, and the files it is compiled into as `compiled_into`, where `library` stands for the files the entry's component is compiled into, with `platforms` and `opt_in` as an entry takes them, and `why` for code that no ruby holds. Each file the SBOM lists takes the license of the code it is wholly made of, with the license of each such code compiled into it; the component's package in the SBOM and its entry in `NOTICES.txt` give its license with those of such code in the ruby; and the license audit holds each such license to the policy as it holds a component's.

### Changed

- **Breaking:** this repository's `licenses.yml` lists, as the `legal` of its entry `ruby`, every piece of code that Ruby's `LEGAL` lists, with its license and the files of each ruby it reaches, and has no entry `ruby-win32`, whose `win32/win32.c` is one of them. Each ruby's SBOM gives Ruby's package, and each file that code reaches, the licenses of that code: Onigmo's BSD-2-Clause, Bison's exception to the GPL, `dtoa`, `Ruby-pty`, `HPND-Markus-Kuhn`, Unicode-3.0, BSL-1.0, ISC, CC0-1.0, and the rest. A caller's `licenses.yml` that keeps `ruby-win32` lists `win32/win32.c` twice, and the pin watch no longer moves that entry's version.
- The license audit takes `dtoa`, `HPND-Markus-Kuhn`, `Ruby-pty`, `LicenseRef-public-domain`, `LicenseRef-X0213-tables`, and `LicenseRef-Unicode-mapping-files` as licenses that ask only for their notices, and `GCC-exception-2.0-note` as an exception that makes the license it follows ask only for its notice, as `docs/contributors/licensing.md` rules them.
- Each ruby's SBOM gives every file it lists, as its `licenseConcluded`, the license of the component that owns the file and of each component compiled into it, joined by `AND`, where it gave `NOASSERTION`; each component's package lists those licenses as its `licenseInfoFromFiles`; and the ruby's own package declares, and concludes, the licenses of every component it holds.

## [0.11.2] - 2026-12-12

### Added

- The license audit takes ICU, the license of ICU 1.8.1 to ICU 57.1, as a license that asks only for its notice, as `docs/contributors/licensing.md` rules it, so a caller's license map can name a component under it.
- The notices and SBOM of every ruby that `rubies.yml` builds list the three IBM mapping tables that Ruby compiles into its Big5 transcoder, `enc/trans/big5`, under Unicode-3.0 AND ICU, with the `LICENSE` of ICU's data repository, which publishes them, among the license texts. A caller's `pins` declares them, as this repository's do: the entry `big5-tables` in `licenses.yml`, with the license text in `notices/icu-data/`. Without them, a ruby's notices give the tables only as Ruby's `LEGAL` lists them, with IBM's copyright and no license.

## [0.11.1] - 2026-12-12

### Added

- The opt-in `aarch64-linux` ruby that `rubies.yml` builds carries, in `notices/sources/glibc/`, the source RPM of the AlmaLinux build of glibc 2.28 whose start code its `bin/ruby` holds, under LGPL-2.1-or-later with no linking exception; the rest of `bin/ruby`'s object code, as `relink/bin/ruby/main.o`; and a `BUILD.txt` with the command that links `bin/ruby` again from that object code. Its `lgpl-sources.tar.gz` holds the same, and its notices name the start code, `bin/ruby`, and where the object code is. A caller's `pins` declares them, as this repository's do: the entries `glibc-start-aarch64` and `glibc-source` in `licenses.yml`, with the license text in `notices/glibc/`, and the source RPM as the `source` of `glibc` in `sources.yml`. Without them, the ruby holds the start code with neither. The build of a ruby whose license map has it carry glibc's source fails unless the glibc of its image is `glibc`'s `version`.
- The build of each glibc Linux ruby links `bin/ruby` again from its object code, as such a `BUILD.txt` says, and fails unless the program it links runs.
- The license audit admits LGPL code linked into a program when the ruby carries the rest of the program's object code beside that code's source, in `notices/sources/SOURCE/relink/PATH/`, and the component that owns the program owns that object code.

## [0.11.0] - 2026-12-12

### Changed

- **Breaking:** the default `aarch64-linux` ruby that `rubies.yml` builds needs glibc 2.39 or later. It is built in PyPA's manylinux_2_39 image for aarch64, against glibc 2.39, whose aarch64 start code, which every program holds, carries glibc's linking exception; glibc 2.28's carries none. The opt-in `aarch64-linux` ruby, and both `x86_64-linux` rubies, still need glibc 2.28. A caller's `pins` declares, in `sources.yml`, manylinux_2_39 for aarch64 by digest as the `aarch64-linux` image of `manylinux`; manylinux_2_28 for aarch64 by digest as the `image` of `glibc`, with the version of that image's glibc, as rpm names its `glibc-devel`, as `glibc`'s `version`; and, as `almalinux-10-perl`, the AlmaLinux 10 Perl packages that manylinux_2_39 lacks, as this repository's pins do. Without them, the `aarch64-linux` build fails. The build of each glibc Linux ruby fails unless it is linked against the glibc of its floor.

## [0.10.1] - 2026-12-12

### Added

- An entry of a caller's `licenses.yml` with `opt_in: false` describes only what the default rubies of its platforms hold, and the license audit leaves it out of their opt-in rubies, as it leaves an entry with `opt_in: true` out of their default rubies.

## [0.10.0] - 2026-12-12

### Added

- `source.yml`, a reusable workflow that makes Ruby's source from the commit of Ruby's master that the calling repository's record names, with Ruby's `tool/make-snapshot`, as Ruby makes its snapshots, and uploads it as one gzip tarball, `ruby-source.tar.gz`, in an artifact of the caller's run. Its outputs are the artifact's name and the tarball's SHA-256, which `rubies.yml` takes as `source` and `source-sha256`. Its inputs are `ref`, the commit of outfit-rb/build-tools the caller calls it at; `record`, the path of the caller's record; and `artifact`, the artifact's name, `source` unless given. Its job asks the caller for `contents: read`. The record is YAML that gives the commit's whole hash as `revision`, the day of the commit as `date`, Ruby's version at it as `version`, the container image whose tools make the tarball, by digest, as `image`, the SHA-256 of the tar that `git archive --format=tar` in that image makes of the commit as `sha256`, and the SHA-256 of each bundled gem, by its file name, as `gems`. The job checks the commit's files and each gem against the record before anything reads them, and runs `tool/make-snapshot` without network, so a make fails rather than read anything the record doesn't pin. One record makes the same tarball each time.
- `.github/scripts/ruby-source.sh`, run with docker or podman from a checkout of outfit-rb/build-tools. `ruby-source.sh record RECORD [CHANGELOG]`, run from the calling repository's checkout, writes to `RECORD` the record of the newest commit of Ruby's master that `source.yml` reads, made with the image the script pins, and gives the commit an entry in `CHANGELOG` under Unreleased, `- Ruby's master of DATE, VERSION at [REVISION](https://github.com/ruby/ruby/tree/REVISION).`, in place of any entry of Ruby's master there. `ruby-source.sh make RECORD FOLDER` makes `FOLDER/ruby-source.tar.gz` from a record, as `source.yml` does.

### Changed

- **Breaking:** the `snapshot` input of `pins.yml` and of `vulnerabilities.yml` is the path of the caller's record of a commit of Ruby's master, as `source.yml` reads it, in place of a record of a day's snapshot that Ruby published. `vulnerabilities.yml` still asks about the Ruby of a release made from a record of a day's snapshot.

### Removed

- **Breaking:** `snapshot.yml`, which recorded in the caller's trunk the snapshot of Ruby's master that Ruby published that day, and started the caller's CI. Ruby replaces that snapshot each day, so a record of it built nothing once Ruby made the next. A caller records the newest commit of Ruby's master with `ruby-source.sh record`, in a workflow of its own that commits the record.
- **Breaking:** the `snapshot` input of `rubies.yml`, which built every ruby from a record of a day's snapshot that Ruby published. A caller builds from a commit of Ruby's master by making its source with `source.yml`, in a job before its call of `rubies.yml`, and giving the artifact and its SHA-256 as `source` and `source-sha256`.

### Fixed

- `vulnerabilities.yml` asks about the Ruby of a release whose record of Ruby's master names a commit, as `source.yml` takes it, by that commit, as it asks about one whose record names a day's snapshot. A record that is no YAML mapping fails only its release, with an error that names it, where it stopped the whole run.

## [0.9.0] - 2026-12-12

### Changed

- **Breaking:** `rubies.yml` builds each ruby's OpenSSL from its source with the platform's series in the caller's `patches` of the line of the OpenSSL that `sources.yml` pins, such as `openssl/3.5` for OpenSSL 3.5.10, and takes the lines of each ruby's `openssl.rb` that tell OpenSSL where its CA certificates are from the platform's series of Ruby's line, as it takes every other change to Ruby's source. It made both changes in code before. A caller's `patches` needs outfit-rb/patches at 6906e34 or a later commit: at an earlier commit with no `openssl/`, every build fails at OpenSSL, and at d9e8930, which has `openssl/` and no patches to `openssl.rb`, the OpenSSL of the musl Linux, Windows, and phone rubies would trust neither the CA certificates the ruby carries nor the file in `SSL_CERT_FILE`. Each ruby trusts the same CA certificates as it did, and `SSL_CERT_FILE` has the same effect.

## [0.8.10] - 2026-12-12

### Fixed

- `vulnerabilities.yml` gives the run's token to the task that keeps the issues on standard input and leaves it out of the task's environment, as `ruby-issues.yml` does. It had set the token in the task's environment, which every process the task starts inherits.

## [0.8.9] - 2026-12-12

### Added

- `vulnerabilities.yml`, a reusable workflow that keeps one open issue in the calling repository for each known vulnerability in code that a ruby the caller has published holds. For each platform's default and opt-in ruby, it takes the newest of the caller's releases that holds that ruby, and asks OSV and GitHub's security advisories about each pin in `inputs/sources.yml` at the commit of that release's tag, for the code that `inputs/licenses.yml` at that commit gives the ruby. Each issue is titled `Known vulnerability in NAME: RECORD`, and lists each release and ruby that holds an affected version, with what fixes it. The workflow writes a changed finding into its open issue, and closes the issue once no published ruby holds an affected version; an issue that a person closed stays closed. The run fails when a source of advisories, a release, or a file of one can't be read. Its inputs are `ref`, the commit of outfit-rb/build-tools the caller calls it at, and `snapshot`, the path of the caller's record of a day's snapshot of Ruby's master, as `rubies.yml` takes it, with which the workflow asks about the Ruby of each release by the revision in that release's record. Its job asks the caller for `contents: read` and `issues: write`.

## [0.8.8] - 2026-12-12

### Added

- The build of the iOS ruby in `rubies.yml` links, for each slice of `OutfittedRuby.xcframework`, a program that embeds the ruby and names a CA certificate file with `ruby_embed_ssl_cert_file`, with Xcode's compiler against the slice's `OutfittedRuby.framework`, and fails unless the slice's openssl extension imports the variable from `OutfittedRuby`. A caller's `patches` whose iOS series leaves out `ruby-embed-ssl-cert-file.patch` fails the iOS build.

## [0.8.7] - 2026-12-12

### Fixed

- The notices and SBOM of every ruby that `rubies.yml` builds name the releases of the calling repository, which publishes the ruby. They named outfit-rb/builds' releases for every caller, so a ruby of outfit-rb/builds-dev named the wrong repository. The SBOM's `documentNamespace` and the ruby package's `downloadLocation` hold the calling repository's address, and `NOTICES.txt` gives the address of the source bundle in that repository's releases. A build with no calling repository, such as one run on a computer, names outfit-rb/build-tools.

## [0.8.6] - 2026-12-12

### Fixed

- The notices of every ruby that `rubies.yml` builds hold the calling repository's commit that the run built it at, with that repository's address. `NOTICES.txt` holds the address of the repository's files at the commit, such as `https://github.com/outfit-rb/builds/tree/COMMIT`, which hold the pins, license map, notices, patches, and snapshot record the caller declares, and its pin of outfit-rb/build-tools. The SBOM holds the commit as the ruby package's `versionInfo`, as it did, and the address as its `sourceInfo`, and the source bundle's `README.txt` and each `BUILD.txt` hold the address too. The notices of the musl Linux rubies held the caller's commit, those of every other ruby outfit-rb/build-tools' commit, with no repository, and `NOTICES.txt` held neither.

## [0.8.5] - 2026-12-12

### Added

- The build of the Android ruby in `rubies.yml` links, for each ABI, a program that embeds the ruby and names a CA certificate file with `ruby_embed_ssl_cert_file`, with the NDK's compiler against `libruby.so`, and fails unless the ruby's openssl extension needs `libruby.so` and imports the variable. A caller's `patches` whose Android series leaves out `ruby-embed-ssl-cert-file.patch` fails the Android build.

## [0.8.4] - 2026-12-12

### Added

- The build of each Windows ruby in `rubies.yml` compiles a program that embeds the ruby and names a CA certificate file with `ruby_embed_ssl_cert_file`, in the MSYS2 that builds the ruby, against the import library of Ruby's DLL, and runs it with only Windows' folders and the ruby's `bin/` on `PATH`. The build fails unless the ruby's OpenSSL trusts that file and not the one in `SSL_CERT_FILE`, as each macOS and Linux ruby's build does. A caller's `patches` whose Windows series leaves out `ruby-embed-ssl-cert-file.patch` fails that platform's build.

## [0.8.3] - 2026-12-12

### Changed

- The Android job of `rubies.yml` installs no NDK but the one that `sources.yml` pins under `mobile`, the caller's when it declares `pins`, which the Android ruby is built with. It installed a second NDK as well, the one this repository pinned apart from `sources.yml`, with a JDK, packages of Android's SDK, an emulator, and two system images, some 5 GB that no step of the job used.
- `pins.yml` moves a caller's pin of the NDK, `ndk` under `mobile` in `sources.yml`, to the newest stable NDK that Google's SDK repository lists, as it moves the caller's other pins. It moved that pin only to the NDK this repository pinned at the release the caller pins.

## [0.8.2] - 2026-12-12

### Added

- The build of each macOS and Linux ruby in `rubies.yml` compiles and runs a program that embeds the ruby and names a CA certificate file with `ruby_embed_ssl_cert_file`, and fails unless the ruby's OpenSSL trusts that file and not the one in `SSL_CERT_FILE`. A caller's `patches` whose series for such a platform leaves out `ruby-embed-ssl-cert-file.patch` fails that platform's build.

## [0.8.1] - 2026-12-12

### Changed

- The job of `rubies.yml` for a platform whose ruby can't build, or fails ruby/spec, uploads what failed as the artifact `unreleased-PLATFORM` without `report-failures` too, and still fails, so setdef/Cutter's release workflow releases no ruby from the run. A caller whose release holds every platform's ruby or none can call `ruby-issues.yml` after its release job, as a caller with `report-failures` does, to keep an issue open for each such platform until a release holds that platform's ruby.

## [0.8.0] - 2026-12-12

### Changed

- **Breaking:** each Windows ruby holds `libz-1.dll` and `libffi-8.dll`, the DLLs that a gem's extension compiled against MSYS2's zlib or libffi imports, in `bin/`, beside `ruby.exe` and Ruby's DLL, and has no `bin/ruby_builtin_dlls/`, where no extension found them. Such an extension loads through `bin/ruby.exe` with nothing of MSYS2 on `PATH`, and through a program that embeds Ruby's DLL from `bin/`, or that gives `bin/` to `SetDllDirectoryW`. A caller's `pins` declares the two DLLs at their paths in `bin/` in `licenses.yml`, as this repository's entries `zlib-msys2-dll` and `libffi-msys2-dll` do; with their old paths, the license audit fails the Windows rubies.
- The build of each Windows ruby compiles an extension against MSYS2's zlib and libffi, and archives no ruby unless that extension loads through `bin/ruby.exe` with only Windows' folders on `PATH`.

## [0.7.1] - 2026-12-12

### Fixed

- Each ruby's `NOTICES.txt` holds, as `ruby/LEGAL`, the `LEGAL` of the Ruby source that the ruby is built from: the tarball of the Ruby pin in a caller's `pins`, or of its `snapshot` or `source`. It held the copy in the pins' `notices/ruby/LEGAL`, which no move of the Ruby pin kept in step with Ruby's source. A caller's `pins` needs no `notices/ruby/LEGAL`, and a copy there never ships.

## [0.7.0] - 2026-12-12

### Changed

- **Breaking:** the macOS, glibc Linux, and musl Linux rubies are built with their platform's series of Outfit's patches, as the iOS, Android, and Windows rubies are, so a caller's `patches` holds a series for each of `arm64-darwin`, `x86_64-linux`, `aarch64-linux`, `x86_64-linux-musl`, and `aarch64-linux-musl` in the line of the Ruby it builds; without one, that platform's build fails. The musl builds apply the series with git, so a caller's `sources.yml` pins `git` under `alpine-packages`, as this repository's pins `2.54.1-r0`. outfit-rb/patches has the series from 280ec02, where `ruby-embed-ssl-cert-file.patch` gives every ruby `ruby_embed_ssl_cert_file`, with which a program that embeds the ruby names the CA certificate file its OpenSSL trusts by default, with nothing in the environment.

## [0.6.1] - 2026-12-12

### Changed

- `pins.yml` keeps an issue in the calling repository for a reverted move of the caller's pin of outfit-rb/build-tools, titled `Pin held back: build-tools VERSION`, or of its submodule of outfit-rb/patches, titled `Pin held back: patches COMMIT`, as it keeps one for each pin in `inputs/`, and closes it once a later move ends the hold. It held such a pin back with no issue.

## [0.6.0] - 2026-12-12

### Added

- `rubies.yml` builds an opt-in ruby for every platform, iOS and Android included, beside its default ruby, and checks its license audit, its notices, and its SBOM as it checks the default ruby's. The artifact `release` holds each opt-in ruby's archive, notices, and SBOM, named with `_optin` after the platform's word, such as `ruby-VERSION.macos_optin.tar.gz`. An opt-in ruby that holds no more than its platform's default ruby holds the same files.
- `rubies.yml` checks the opt-in ruby of `x86_64-linux` and `aarch64-linux`, whose Ruby links libxcrypt, with all of ruby/spec, as it checks each default ruby; with `report-failures`, a platform whose opt-in ruby fails the check is left out of the release, as one whose default ruby fails.

### Changed

- **Breaking:** the license audit holds each default ruby to the licenses that `docs/contributors/licensing.md` rules for both rubies, and each opt-in ruby to those and the licenses it rules for the opt-in ruby only. A default ruby that holds code under MPL-2.0, CC-BY-2.5, the LGPL, GPL-1.0-or-later, or GPL-2.0-or-later fails its build, and so does any ruby that holds code under a license the file has no ruling for, such as 0BSD, EPL-2.0, CPL-1.0, or WTFPL, which the audit allowed before. A caller's `licenses.yml` marks with `opt_in: true` each entry for code that only the opt-in rubies may hold, and gives rdoc's license without CC-BY-2.5.
- No ruby holds the Silk icons of rdoc's Darkfish template, under CC-BY-2.5, which none of Darkfish's templates, stylesheets, or scripts names, in the installed gem or in its cached `.gem`. A caller's `licenses.yml` may give rdoc's license without CC-BY-2.5, as this repository's does.
- The default rubies of `x86_64-linux` and `aarch64-linux` hold no libxcrypt, whose license is LGPL-2.1-or-later. Their `String#crypt` is Ruby's own, which computes the traditional DES hash and no other, and the artifact `release` holds no `lgpl-sources.tar.gz` for them. Their opt-in rubies hold libxcrypt, for its other hash formats, with its source. A caller's `licenses.yml` marks with `opt_in: true` each entry that describes only what a platform's opt-in ruby holds, as this repository's marks libxcrypt's three; an entry without it describes both rubies.
- **Breaking:** the second ruby of a glibc Linux platform, which `rubies.yml` puts in the artifact `release` beside the platform's default ruby, is its opt-in ruby, and its files are named with `_optin` after the platform's word in place of `_copyleft`, such as `ruby-VERSION.x86_64_linux_optin.tar.gz`, whose folder is `ruby-x86_64_linux_optin`.

## [0.5.1] - 2026-12-12

### Fixed

- The job "The release's files" of `rubies.yml` checks a ruby whose platform ships nothing whose source a release publishes, such as a musl Linux or Windows ruby built from this repository's pins. It expected an LGPL source bundle beside every Linux and Windows ruby, and failed on the first such ruby that had none, so the run released nothing. It compares the bundle with the ruby's `notices/sources/` when the caller's license map lists code on that platform whose source a release publishes, and otherwise checks that the ruby holds no `notices/sources/`.

## [0.5.0] - 2026-12-12

### Changed

- **Breaking:** the ARM64 Windows ruby holds LLVM's C++ runtime, `libc++.dll` and `libunwind.dll`, in `bin/`, from the CLANGARM64 packages of the MSYS2 it is built in, so a gem's C++ extension compiled with that MSYS2's `clang++`, or precompiled for `aarch64-mingw-ucrt` against that runtime, loads on a computer without MSYS2. A caller's `pins` declares them in `licenses.yml`, as this repository's entry `llvm-cxx-runtime-msys2-dll` does, with their license texts in `notices/llvm/`; without them, the license audit fails the ARM64 Windows rubies.

## [0.4.0] - 2026-12-12

### Changed

- **Breaking:** `pins.yml` watches a caller's CA certificates, `ca-certificates` under `mobile` and `musl-ruby` in `sources.yml`, as a crate of webpki-root-certs in crates.io's index, and fails on a pin of anything else, such as curl's extract of Mozilla's CA certificates. It moves the pins with the SHA-256 the index lists for the new crate, and moves the SHA-256 that the caller's license map records for each ruby's bundle, in its entries `ca-certificates` and `ca-certificates-windows`, to that of the bundle made from the new crate. This repository's `inputs/` pins webpki-root-certs 1.0.12, with those entries under CDLA-Permissive-2.0 and the crate's `LICENSE` as their notice in `notices/ca-certificates/`.

## [0.3.5] - 2026-12-12

### Added

- A caller's `pins` can give the CA certificates, `ca-certificates` under `mobile` and `musl-ruby` in `sources.yml`, as a crate of webpki-root-certs from crates.io, in which rustls publishes the Common CA Database's root certificates that Mozilla trusts for TLS, under CDLA-Permissive-2.0. Each ruby then holds those certificates as a PEM bundle where it holds its CA bundle: `libexec/cert.pem`, or `lib/ruby/ABI/etc/ssl/cert.pem` on Windows. The bundle gives each certificate under the name the crate gives it, after a header that names the crate and its license. A PEM bundle, such as curl's extract of Mozilla's CA certificates, is still held as it was downloaded.

## [0.3.4] - 2026-12-12

### Added

- The license audit takes CDLA-Permissive-2.0 as a license that asks only that its text go with what it covers, as `docs/contributors/licensing.md` rules it, so a caller's license map can name a component under it.

## [0.3.3] - 2026-12-12

### Added

- `pins.yml` moves the caller's submodule of outfit-rb/patches, the one its calls of `rubies.yml` give as `patches`, to the newest commit of outfit-rb/patches' `trunk` whose CI passed. The move comes after the pin of outfit-rb/build-tools and before the pins of `inputs/`, in a commit of its own, with an entry in the caller's changelog of the commit it moved to and the one it moved from. A caller whose calls of `rubies.yml` give no `patches` has nothing moved, and a run fails when the submodule they give isn't one, or when none of the 100 newest commits of outfit-rb/patches' `trunk` passed its CI.

## [0.3.2] - 2026-12-12

### Added

- The input `report-failures` of `rubies.yml`. With `true`, the job of a platform whose ruby can't build, or fails ruby/spec, succeeds with none of that ruby's files, and uploads what failed, the step and the end of what it wrote, as the artifact `unreleased-PLATFORM`; the artifact `release` then holds the ruby of each platform that built and passed, and setdef/Cutter's release workflow releases those. With `false`, the default, such a job fails, and Cutter releases no ruby from the run.
- `ruby-issues.yml`, a reusable workflow that a caller of `rubies.yml` with `report-failures` calls after Cutter's release job, with the inputs `ref` and `released`, the tag that Cutter's job published, or empty when it published none. It keeps one open issue in the calling repository for each platform whose ruby the run couldn't release, titled `Can't release the ruby for PLATFORM`, with what failed and a link to the run; writes each later failure into that issue while it is open; and closes it once the release whose tag is `released` holds that platform's ruby. It reads every artifact of the run whose name begins with `unreleased-` as a build job's record. Its job asks the caller for `contents: read` and `issues: write`.

## [0.3.1] - 2026-12-12

### Fixed

- The Windows jobs of `rubies.yml` compile the extensions of ruby/spec's C API specs, and run those specs. The check ran without MSYS2's `make` on `PATH`, so a runner's MinGW `make` took its place, read none of the paths mkmf writes, and every C API spec failed while loading.

## [0.3.0] - 2026-12-12

### Changed

- **Breaking:** a caller's `pins` declares, in `sources.yml` under `alpine-packages`, the version of Alpine's `tzdata` (in this repository's pins, `tzdata: 2026f-r0`). The musl jobs of `rubies.yml` install it before they check a musl ruby with ruby/spec, and fail when the caller's pins lack it.

### Fixed

- The musl jobs of `rubies.yml` pass ruby/spec's examples of `Time` in a named time zone, such as `America/New_York`. The Alpine image held no time zone database, so musl took every such zone for UTC.

## [0.2.1] - 2026-12-12

### Added

- The inputs `source` and `source-sha256` of `rubies.yml`: the name of an artifact of the calling run that holds Ruby's source as one gzip tarball shaped as a release's, such as one that Ruby's `tool/make-snapshot` makes of a revision no day's snapshot holds, and the SHA-256 the job that made it computed. Every ruby is built from that tarball, checked against that SHA-256, in place of the Ruby pin of the caller's `pins` or `snapshot`. The artifact's name can't begin with `ruby-`.

## [0.2.0] - 2026-12-12

### Changed

- **Breaking:** `pins.yml` pushes the moves with a token of the caller's GitHub App, which it takes through three new required settings, the ones setdef/Cutter's release workflow takes: the input `app-id`, the App's ID or client ID; the input `app-environment`, the name of the caller's environment that holds the App's private key, whose deployment rules have to allow `trunk`; and the secret `app-private-key`, the key, which the call passes by name even when the secret exists only in that environment. The App needs the contents and workflows permissions on the caller, and the token `pins.yml` mints from it is for the calling repository alone, with only those two permissions. Its job asks the caller for `contents: read`, `issues: write`, and `actions: read`.

### Removed

- The secret `token` of `pins.yml`: it pushes every move with the App's token, the move of the pin of outfit-rb/build-tools included.
- The input `workflow` of `pins.yml`: GitHub starts the caller's CI on the push of the moves.

## [0.1.3] - 2026-12-12

### Added

- When a ruby fails an example of ruby/spec that no reason explains, the log of its `rubies.yml` job gives what MSpec said of the example, its message and where it failed, below the error line with the example's description.

## [0.1.2] - 2026-12-12

### Fixed

- `pins.yml` leaves a blank line between the heading `## [Unreleased]` and the first entry it adds to a changelog that ends with that heading.

## [0.1.1] - 2026-12-12

### Added

- `pins.yml`, a reusable workflow that keeps the calling repository's pins current. It moves the caller's pin of outfit-rb/build-tools first, in every workflow that calls one of this repository's, to the commit of the newest release in the pin's line, and then each pin of the caller's `inputs/sources.yml` that its upstream has released a newer version of, with its entries in `inputs/licenses.yml`. Each move is a commit to the caller's `trunk`, with an entry in its changelog when a ruby holds what it moves, and the workflow starts the caller's CI workflow on them. Its inputs are `ref`, `snapshot`, `changelog`, `workflow`, and `push`, and its secret `token` moves the pin of outfit-rb/build-tools, which GitHub lets no run's token push.

## [0.1.0] - 2026-12-12

### Added

- `rubies.yml`, a reusable workflow that builds each platform's rubies on a runner of that platform, audits their licenses, checks them with all of ruby/spec on every platform but iOS and Android, and uploads the files a release publishes as the artifact `release`, which setdef/Cutter's release workflow takes.
- The input `ref` of `rubies.yml`: the commit of outfit-rb/build-tools that the caller calls the workflow at, whose code builds every ruby.
- The input `pins` of `rubies.yml`: the path of a folder in the calling repository with `sources.yml`, `licenses.yml`, and `notices/`, which every ruby is built from and audited against in place of this repository's.
- The input `patches` of `rubies.yml`: the path of the calling repository's submodule of outfit-rb/patches, whose series every ruby's build applies.
- The input `snapshot` of `rubies.yml`: the path of a record, in the calling repository, of a day's snapshot of Ruby's master, which every ruby is built from.
- `snapshot.yml`, a reusable workflow that records the day's snapshot of Ruby's master in the calling repository, with an entry in its changelog, in a commit to its `trunk`, and starts its CI workflow on that commit, with the inputs `ref`, `record`, `changelog`, and `workflow`.

[Unreleased]: https://github.com/outfit-rb/build-tools/compare/v1.8.0...HEAD
[1.8.0]: https://github.com/outfit-rb/build-tools/releases/tag/v1.8.0
[1.7.0]: https://github.com/outfit-rb/build-tools/releases/tag/v1.7.0
[1.6.0]: https://github.com/outfit-rb/build-tools/releases/tag/v1.6.0
[1.5.0]: https://github.com/outfit-rb/build-tools/releases/tag/v1.5.0
[1.4.0]: https://github.com/outfit-rb/build-tools/releases/tag/v1.4.0
[1.3.0]: https://github.com/outfit-rb/build-tools/releases/tag/v1.3.0
[1.2.0]: https://github.com/outfit-rb/build-tools/releases/tag/v1.2.0
[1.1.0]: https://github.com/outfit-rb/build-tools/releases/tag/v1.1.0
[1.0.0]: https://github.com/outfit-rb/build-tools/releases/tag/v1.0.0
[0.23.5]: https://github.com/outfit-rb/build-tools/releases/tag/v0.23.5
[0.23.4]: https://github.com/outfit-rb/build-tools/releases/tag/v0.23.4
[0.23.3]: https://github.com/outfit-rb/build-tools/releases/tag/v0.23.3
[0.23.2]: https://github.com/outfit-rb/build-tools/releases/tag/v0.23.2
[0.23.1]: https://github.com/outfit-rb/build-tools/releases/tag/v0.23.1
[0.23.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.23.0
[0.22.14]: https://github.com/outfit-rb/build-tools/releases/tag/v0.22.14
[0.22.13]: https://github.com/outfit-rb/build-tools/releases/tag/v0.22.13
[0.22.12]: https://github.com/outfit-rb/build-tools/releases/tag/v0.22.12
[0.22.11]: https://github.com/outfit-rb/build-tools/releases/tag/v0.22.11
[0.22.10]: https://github.com/outfit-rb/build-tools/releases/tag/v0.22.10
[0.22.9]: https://github.com/outfit-rb/build-tools/releases/tag/v0.22.9
[0.22.8]: https://github.com/outfit-rb/build-tools/releases/tag/v0.22.8
[0.22.7]: https://github.com/outfit-rb/build-tools/releases/tag/v0.22.7
[0.22.6]: https://github.com/outfit-rb/build-tools/releases/tag/v0.22.6
[0.22.5]: https://github.com/outfit-rb/build-tools/releases/tag/v0.22.5
[0.22.4]: https://github.com/outfit-rb/build-tools/releases/tag/v0.22.4
[0.22.3]: https://github.com/outfit-rb/build-tools/releases/tag/v0.22.3
[0.22.2]: https://github.com/outfit-rb/build-tools/releases/tag/v0.22.2
[0.22.1]: https://github.com/outfit-rb/build-tools/releases/tag/v0.22.1
[0.22.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.22.0
[0.21.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.21.0
[0.20.2]: https://github.com/outfit-rb/build-tools/releases/tag/v0.20.2
[0.20.1]: https://github.com/outfit-rb/build-tools/releases/tag/v0.20.1
[0.20.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.20.0
[0.19.11]: https://github.com/outfit-rb/build-tools/releases/tag/v0.19.11
[0.19.10]: https://github.com/outfit-rb/build-tools/releases/tag/v0.19.10
[0.19.9]: https://github.com/outfit-rb/build-tools/releases/tag/v0.19.9
[0.19.8]: https://github.com/outfit-rb/build-tools/releases/tag/v0.19.8
[0.19.7]: https://github.com/outfit-rb/build-tools/releases/tag/v0.19.7
[0.19.6]: https://github.com/outfit-rb/build-tools/releases/tag/v0.19.6
[0.19.5]: https://github.com/outfit-rb/build-tools/releases/tag/v0.19.5
[0.19.4]: https://github.com/outfit-rb/build-tools/releases/tag/v0.19.4
[0.19.3]: https://github.com/outfit-rb/build-tools/releases/tag/v0.19.3
[0.19.2]: https://github.com/outfit-rb/build-tools/releases/tag/v0.19.2
[0.19.1]: https://github.com/outfit-rb/build-tools/releases/tag/v0.19.1
[0.19.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.19.0
[0.18.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.18.0
[0.17.8]: https://github.com/outfit-rb/build-tools/releases/tag/v0.17.8
[0.17.7]: https://github.com/outfit-rb/build-tools/releases/tag/v0.17.7
[0.17.6]: https://github.com/outfit-rb/build-tools/releases/tag/v0.17.6
[0.17.5]: https://github.com/outfit-rb/build-tools/releases/tag/v0.17.5
[0.17.4]: https://github.com/outfit-rb/build-tools/releases/tag/v0.17.4
[0.17.3]: https://github.com/outfit-rb/build-tools/releases/tag/v0.17.3
[0.17.2]: https://github.com/outfit-rb/build-tools/releases/tag/v0.17.2
[0.17.1]: https://github.com/outfit-rb/build-tools/releases/tag/v0.17.1
[0.17.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.17.0
[0.16.3]: https://github.com/outfit-rb/build-tools/releases/tag/v0.16.3
[0.16.2]: https://github.com/outfit-rb/build-tools/releases/tag/v0.16.2
[0.16.1]: https://github.com/outfit-rb/build-tools/releases/tag/v0.16.1
[0.16.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.16.0
[0.15.4]: https://github.com/outfit-rb/build-tools/releases/tag/v0.15.4
[0.15.3]: https://github.com/outfit-rb/build-tools/releases/tag/v0.15.3
[0.15.2]: https://github.com/outfit-rb/build-tools/releases/tag/v0.15.2
[0.15.1]: https://github.com/outfit-rb/build-tools/releases/tag/v0.15.1
[0.15.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.15.0
[0.14.2]: https://github.com/outfit-rb/build-tools/releases/tag/v0.14.2
[0.14.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.14.0
[0.13.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.13.0
[0.12.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.12.0
[0.11.2]: https://github.com/outfit-rb/build-tools/releases/tag/v0.11.2
[0.11.1]: https://github.com/outfit-rb/build-tools/releases/tag/v0.11.1
[0.11.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.11.0
[0.10.1]: https://github.com/outfit-rb/build-tools/releases/tag/v0.10.1
[0.10.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.10.0
[0.9.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.9.0
[0.8.10]: https://github.com/outfit-rb/build-tools/releases/tag/v0.8.10
[0.8.9]: https://github.com/outfit-rb/build-tools/releases/tag/v0.8.9
[0.8.8]: https://github.com/outfit-rb/build-tools/releases/tag/v0.8.8
[0.8.7]: https://github.com/outfit-rb/build-tools/releases/tag/v0.8.7
[0.8.6]: https://github.com/outfit-rb/build-tools/releases/tag/v0.8.6
[0.8.5]: https://github.com/outfit-rb/build-tools/releases/tag/v0.8.5
[0.8.4]: https://github.com/outfit-rb/build-tools/releases/tag/v0.8.4
[0.8.3]: https://github.com/outfit-rb/build-tools/releases/tag/v0.8.3
[0.8.2]: https://github.com/outfit-rb/build-tools/releases/tag/v0.8.2
[0.8.1]: https://github.com/outfit-rb/build-tools/releases/tag/v0.8.1
[0.8.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.8.0
[0.7.1]: https://github.com/outfit-rb/build-tools/releases/tag/v0.7.1
[0.7.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.7.0
[0.6.1]: https://github.com/outfit-rb/build-tools/releases/tag/v0.6.1
[0.6.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.6.0
[0.5.1]: https://github.com/outfit-rb/build-tools/releases/tag/v0.5.1
[0.5.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.5.0
[0.4.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.4.0
[0.3.5]: https://github.com/outfit-rb/build-tools/releases/tag/v0.3.5
[0.3.4]: https://github.com/outfit-rb/build-tools/releases/tag/v0.3.4
[0.3.3]: https://github.com/outfit-rb/build-tools/releases/tag/v0.3.3
[0.3.2]: https://github.com/outfit-rb/build-tools/releases/tag/v0.3.2
[0.3.1]: https://github.com/outfit-rb/build-tools/releases/tag/v0.3.1
[0.3.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.3.0
[0.2.1]: https://github.com/outfit-rb/build-tools/releases/tag/v0.2.1
[0.2.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.2.0
[0.1.3]: https://github.com/outfit-rb/build-tools/releases/tag/v0.1.3
[0.1.2]: https://github.com/outfit-rb/build-tools/releases/tag/v0.1.2
[0.1.1]: https://github.com/outfit-rb/build-tools/releases/tag/v0.1.1
[0.1.0]: https://github.com/outfit-rb/build-tools/releases/tag/v0.1.0
