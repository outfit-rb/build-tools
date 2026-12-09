# Runtimes

A runtime is the part of an app Fledge doesn't build per app: a relocatable CRuby with its standard library and default and bundled gems, Fledge's launchers, the tools a build needs on that platform, and the notices of everything in it. Fledge's CI builds one per platform from pinned inputs, and the release publishes them; the gem downloads the one it needs (ADR 109). This document maps both halves: building runtimes in `tasks/`, and finding them in `lib/`.

## Where fledge build finds a runtime

`Runtimes#archive(platform)` answers a path to the platform's archive, `fledge-runtime-VERSION-PLATFORM.tar.gz`. The name is the one this Fledge's version builds:

1. **`FLEDGE_RUNTIME_DIR`,** when set, is the only place it looks. A file there must match its SHA-256, unless `FLEDGE_RUNTIME_DIR_UNCHECKED` is set. This is how a contributor builds apps on a runtime built locally.
2. **The cache,** `XDG_CACHE_HOME/fledge/runtimes` or `~/.cache/fledge/runtimes`, when its copy's SHA-256 matches. One that doesn't is downloaded again.
3. **A download,** from `FLEDGE_RUNTIME_MIRROR/vVERSION` when set, or else from the release, where VERSION is the one the name carries, into the cache, through `Download.save`: locked against a second process downloading the same file, retried on transient failures, given up when it stalls, and kept only once its SHA-256 matches.

A platform's copyleft runtime (ADR 108) is `fledge-runtime-VERSION-PLATFORM-copyleft.tar.gz`, found the same way by a `Runtimes` made with `copyleft: true`, which never takes the default runtime in its place: the two hold different components, and an app's Ruby would behave otherwise than its developer chose.

A Fledge that has no SHA-256 for a runtime refuses to download it. `Runtimes#at_hand` is the no-network form, for `--from`, which must not download.

`RuntimeContents.read` lists an archive with `tar` and reads its `rbconfig.rb` and `RUBY_DESCRIPTION` without unpacking it: the Ruby version and patch level, the arch, the gem folder and the gems it holds, its shared libraries, its RubyGems plugins, its executables, and its extension API folder. Gems, Linkage, and the CLI's Ruby check all read these instead of guessing.

## What a runtime holds

| Part | Where in the archive |
| - | - |
| Ruby, its standard library, default gems, and bundled gems | `bin`, `lib`, `include`, `libexec` (on Windows, under `ruby`) |
| the launchers | `launcher`, and on Windows `launcherw.exe` too |
| build tools | `tools`: on Windows rcedit, NSIS, and `llvm-readobj.exe`; on Linux the AppImage runtime |
| Ruby's description | `RUBY_DESCRIPTION`, which the build reads and the app doesn't carry |
| notices | `notices`, with the sources of LGPL components, written by the [license audit](license-audit.md) |

`Assembly::RuntimeFolder` moves all of it into the app except the launchers (which it copies once per program), `tools`, `RUBY_DESCRIPTION`, and what only compiling gems needs: other libraries' headers, static libraries other than `libruby-static`, and `pkgconfig`.

## Where each platform's Ruby comes from

`runtime/sources.yml` pins every input by version and SHA-256, and says which build of Ruby each platform starts from.

`tasks/ruby_archive.rb` builds a Ruby from source, with `ruby-build`'s pins in `sources.yml`. Each macOS and glibc Linux runtime's build runs it, and a Windows runtime's build does the same in MSYS2 (`RuntimeBuilder::WindowsRuby`), so every desktop platform's Ruby is Fledge's. Each platform's `build: fledge` in `sources.yml` tells the license audit which build's components to expect.

The rest of a runtime build is the same on every platform: compile the launchers with hardening flags and check the result has the protections its platform allows (`RuntimeBuilder::Hardening`); prune what no Ruby code reads, and gems' build leftovers, while keeping every default and bundled gem (`::Pruning`); install `runtime/rubygems/operating_system.rb` as RubyGems' defaults, so the runtime looks for gems only in its gem folder; write `RUBY_DESCRIPTION`; run the license audit; and pack the archive.

`RuntimeBuilder::Key` records everything a build depends on (the pins, the launcher's sources, the build tasks, the toolchain's versions), and a build whose key matches the last one reuses its runtime, saying so; a mismatch names what changed.

A `RuntimeBuilder` made with `copyleft: true` builds a Linux or Windows platform's copyleft runtime (ADR 108) the same way, whole, in a work folder of its own, so that the two runtimes of a platform build on one computer without taking each other's place. Its archive, SBOM, NOTICES, and source bundle carry `-copyleft` after the platform's name, and its notices send a recipient to its own source bundle. On glibc Linux it unpacks the Ruby that the default runtime's build kept (`RuntimeBuilder::BuiltRuby`), since the two Rubies have the same inputs; on musl Linux and Windows it compiles Ruby again, as every build there does.

CI builds each glibc Linux platform's copyleft runtime right after its default one, in the same step, and the two travel in one artifact, `runtime-PLATFORM`, since they have the same inputs and the plan decides once whether to build or reuse them; a release publishes both (`RuntimeBuilder.released`). CI builds no musl Linux or Windows copyleft runtime, since its build would compile a second Ruby with the same inputs as the default's.

## Where AppImage's runtime comes from

Every Linux runtime's `tools/appimage-runtime` is AppImage's type 2 runtime, which `RuntimeBuilder::AppImageRuntime` builds from the source of the release `sources.yml` pins, as AppImage's scripts build it but for their patch to libfuse (`RuntimeBuilder::AppImageRuntime` says why), with each library it links taken from a pin. Each of AppImage's builds links the versions its scripts list and the packages Alpine served on the day it ran, so a fix to one of those libraries reached an app only after AppImage built again. Fledge's build links the fix once the library's pin moves, and a move of zlib's pin changes Ruby's zlib extension and this program together.

It links musl statically, so it builds in Alpine. A musl runtime's build, already in Alpine, builds it in place. The glibc image has no musl, so `.github/scripts/glibc-runtime.sh` builds it in the Alpine image the musl runtimes build in before it enters the glibc image, and names the file in `FLEDGE_APPIMAGE_RUNTIME`; the glibc build stops when no such file exists.

## The tasks

| Task | What it does |
| - | - |
| `rake runtime[PLATFORM]` | builds this computer's runtime, or PLATFORM's (such as `android` on a Mac or Linux), into `tmp/runtime` |
| `rake runtime[PLATFORM,copyleft]` | builds PLATFORM's copyleft runtime into `tmp/runtime`, for a Linux or Windows platform |
| `rake runtime:prove[PLATFORM]` | builds the runtime and runs CI's checks of apps built from it, before the push of a runtime change |

## Traps

- **A runtime builds only on the platform it is for,** except Android's.
- **A runtime's glibc floor is 2.28.** The Linux build names any of the runtime's files that needs a newer glibc, since every app built on that runtime would inherit the need.
- **A runtime holds no version of Fledge's.** Its file names hold the version of the release that publishes it, and nothing in it does: its notices and SBOM list the commit that built it, its top folder and its source bundle's folder are named for the platform alone, and the iOS framework's bundle version is Ruby's. So one runtime ships unchanged in every release whose runtime files are the ones it was built from: a run that takes it from an earlier run names its files for its own version (`RuntimeBuilder#name_assets`), and a version commit's run takes every runtime from its parent's run (`tasks/ci_plan.rb`). A build in a container is given the commit as `FLEDGE_COMMIT` (`LicenseAudit.commit`).
- **Pins move together.** A Ruby pin appears in several places; `runtime/upstreams.yml` says which pins each upstream moves, and [Project tools](project-tools.md) moves them.
## What this part doesn't do

- Build a runtime during `fledge build`. Developers never compile Ruby.
- Use the developer's Ruby, or a Ruby on the computer the app runs on.
- Change a released runtime. A fix is a new release.
