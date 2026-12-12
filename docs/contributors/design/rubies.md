# Rubies

A ruby is what a release of rubies, such as one of outfit-rb/builds', publishes for one platform: CRuby built from Ruby's source, with Outfit's patches for that platform, as a folder that works from wherever someone unpacks it, with its notices. On macOS, Linux, and Windows it is a folder with `bin/ruby`, Ruby's library, and its gems. On iOS it is `OutfittedRuby.xcframework`, and on Android `OutfittedRuby.aar`: Ruby as a library, for a program that embeds it. This document maps how the pieces that build, check, and release a ruby fit together.

## From pins to a release

| Step | Where |
| - | - |
| Every input, by version and SHA-256, Ruby's source as one pin | `inputs/sources.yml`, moved by the pin watch (`inputs/upstreams.yml`, `tasks/pin_watch.rb`, `tasks/pin_move.rb`), or a caller's ([What a caller declares](#what-a-caller-declares)) |
| Outfit's changes to Ruby's source, as a series per platform for each line of Ruby | the `patches` submodule, outfit-rb/patches, or a caller's, applied by `RubyBuilder::Patches` |
| Building one platform's ruby on a computer of that platform | `RubyBuilder` (`tasks/ruby_builder.rb`), with a recipe per system: `Darwin`, `Linux`, `Musl`, `Windows`, `IOS`, and `Android` under `tasks/ruby_builder/` |
| Auditing its licenses, and writing its notices, SBOM, and the source of its LGPL libraries | `LicenseAudit`, against `inputs/licenses.yml` ([License audit](license-audit.md)) |
| Naming the files a release publishes | `ReleaseName` (`tasks/release_name.rb`) |
| Checking the ruby with all of ruby/spec | `RubySpec` (`tasks/ruby_spec.rb`) |
| Building every platform in the CI of a repository that releases rubies, and gathering the release's files | `.github/workflows/rubies.yml`, `tasks/release_files.rb` |
| Releasing the rubies | setdef/Cutter's workflows, from that repository's CI |

## What a caller declares

`rubies.yml` is a reusable workflow, which the repositories that release rubies call: outfit-rb/builds, for Ruby's releases, and outfit-rb/builds-dev, for the day's snapshot of Ruby's master. Each job checks out this repository at the commit the caller names (`ref`), and the caller declares what its rubies are built from by paths in its own repository. The jobs check the caller out beside this repository, in `.caller`, and take what each path declares before any build step:

| Input | What the caller declares | What the jobs do with it |
| - | - | - |
| `snapshot` | a record of a day's snapshot of Ruby's master | move Ruby's pin, and the license map's entries of Ruby, to that snapshot (`tasks/ruby_snapshot.rb apply`) |
| `pins` | a folder laid out as `inputs/` is, with `sources.yml`, `licenses.yml`, and `notices/` | copy the three over `inputs/`'s (`.github/scripts/caller-inputs.sh`) |
| `patches` | its submodule of outfit-rb/patches | fetch that submodule's commit from outfit-rb/patches, and check the `patches` submodule out at it (`.github/scripts/caller-inputs.sh`) |

Whatever a caller doesn't declare, the jobs take from this repository, so a caller that declares nothing builds from `inputs/` and the `patches` submodule, as a contributor's `rake ruby` does. The jobs apply a snapshot after the pins, so they move the Ruby pin of the caller's `sources.yml` to the snapshot in the caller's record.

- **A declared file takes the place of this repository's, rather than each reader taking a path.** The builder, the license audit, the snapshot task, the scripts under `.github/scripts/`, and steps of `rubies.yml` itself (the Xcode, the Alpine image) read `inputs/sources.yml`, `inputs/licenses.yml`, and `inputs/notices/` by those paths, some of them inside an Alpine container that sees only the workspace. With the caller's files there, none of them changes, and a contributor's build reads the same paths as CI's.
- **The pins, their license map, and the notices come as one declaration.** The audit refuses a component whose version isn't its pin's, and one with no license text, so a caller's pins with this repository's license map would fail at the end of every build. The step that copies the folder fails when any of the three is missing, before any build starts.
- **A caller pins outfit-rb/patches as this repository does, with a submodule.** The jobs read the commit from the caller's tree, with no need to check its submodules out, and move the `patches` submodule that the checkout of this repository already holds, since the builder loads the series' code (`patches/lib/series.rb`) and the series from that folder. A commit that isn't outfit-rb/patches' fails the fetch, whatever URL the caller's `.gitmodules` gives.
- **`inputs/openssl/` and `inputs/upstreams.yml` stay this repository's.** OpenSSL's Configure target for ARM64 Windows is part of the build code (`RubyBuilder::WindowsRuby`), and no build reads the pin watch's list of upstreams.

## This repository's CI and releases

This repository's CI builds no ruby. It runs the gate on each push, and setdef/Cutter releases the commit whenever the gate passed and `CHANGELOG.md` lists something new. A caller pins a release by its commit, in the `uses:` line that calls `rubies.yml` or `snapshot.yml` and in that call's `ref`.

- **The callers build every platform, so this repository's CI doesn't.** Building every ruby takes a runner of each of nine platforms, and a ruby that failed on one would hold back each release of the code that the other eight build with. outfit-rb/builds-dev builds Ruby's master each day with the commit of this repository it pins.
- **The gate reads the workflows and runs none of them.** actionlint checks `rubies.yml` and `snapshot.yml`, and shellcheck each of their `run:` scripts and the shell scripts under `.github/scripts/`. A change to how a ruby builds is proven before the push by building that ruby with `rake ruby` on each platform the change reaches, as `bin/check` says.
- **A release publishes no file.** A caller runs the workflows from this repository at a commit, never from a download, and GitHub attaches the tagged tree to every release.

## Why a build is shaped this way

- **Each ruby builds on a computer of its platform.** `RubyBuilder#call` refuses any other host, but for Android's ruby, which the NDK builds on x86_64 Linux or on a Mac (`RubyBuilder::Mobile::PLATFORMS`). A cross-built ruby would be checked nowhere it runs.
- **The license audit runs inside the build.** A ruby that breaks the license policy is never archived, so no later step can publish one.
- **A build is reused only when its inputs match.** `RubyBuilder::Key` records everything a ruby is built from, and a build whose key matches the last one reuses its archive and says so; a mismatch names what changed. `RubyBuilder::BuiltRuby` keeps the Ruby that a glibc Linux build compiled, so that the platform's copyleft ruby unpacks it instead of compiling the same inputs again.
- **Nothing in a ruby carries Outfit's version.** Its files are named for the version of Ruby it holds, its notices give the commit that built it, and its top folder is named for its platform alone. So the same ruby can ship unchanged in every release whose inputs are the same.
- **The specs come from Ruby's tarball.** `spec/ruby` and `spec/mspec` there are the ones Ruby's maintainers keep in step with that Ruby, so a move of Ruby's pin moves the specs, and nothing pins them apart.

## Copyleft rubies

A glibc Linux platform has a copyleft ruby beside its default one, built whole in a separate work folder and published under separate names (`ReleaseName::COPYLEFT`, `RubyBuilder.released`). Both include the components `inputs/licenses.yml` lists for their platform, libxcrypt among them as the separate shared library `lib/libcrypt.so.2`. A Windows platform can build one, and no release publishes it.

## Traps

- **Floors.** A glibc Linux ruby builds in the manylinux_2_28 image (`.github/scripts/glibc-ruby.sh`), so nothing it holds needs a glibc newer than 2.28 (`Outfit::Platform::GLIBC_MINIMUM`), and the Linux recipe fails a build whose files do. A macOS ruby's files declare macOS 26.0 (`Outfit::Platform::MACOS_MINIMUM`).
- **A program that loads libruby by its path.** On musl, the dynamic linker finds the libruby an extension needs only along the extension's RUNPATH, so each extension's RUNPATH is the ruby's `lib` from the extension's folder (`RubyBuilder::Musl`); glibc's finds a library already loaded by its name.
- **Windows' C++ compiler.** Ruby's configure takes the x64 MSYS2's `cc.exe` for `CXX` as well, by the name `CC`, on a file system that ignores case, so the x64 Windows ruby is configured with `CXX=g++` (`RubyBuilder::WindowsRuby::CXX_OPTIONS`).
- **Line endings.** A checkout that converts line endings, as GitHub's Windows runners make, would give the patches CRLF; outfit-rb/patches' `.gitattributes` keeps them as written.
- **JITs.** The Android ruby has YJIT and ZJIT, each off until the program turns it on (`RubyBuilder::Android`).

## What this part doesn't do

- Build a ruby for a platform on a computer of another, but for Android's ruby.
- Run a phone's ruby: it runs only inside a program that embeds it, on a simulator, an emulator, or a device.
- Release rubies. A repository that calls `rubies.yml` releases them, from the pins and patches it declares, under its changelog.
- Change a released ruby. A fix is a new release.
