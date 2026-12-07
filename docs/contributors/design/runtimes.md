# Runtimes

A runtime is the part of an app Fledge doesn't build per app: a relocatable CRuby with its standard library and default and bundled gems, Fledge's launchers, the tools a build needs on that platform, and the notices of everything in it. Fledge's CI builds one per platform from pinned inputs, and the release of the commit that run tested publishes them with a `SHA256SUMS` of every asset; the gem downloads the one it needs from its own version's release and checks it against that file (ADR 093). This document maps both halves: building runtimes in `tasks/`, and finding them in `lib/`.

## Where fledge build finds a runtime

`Runtimes#archive(platform)` answers a path to the platform's archive, `fledge-runtime-VERSION-PLATFORM.tar.gz`, where VERSION is this Fledge's:

1. **`FLEDGE_RUNTIME_DIR`,** when set, is the only place it looks. A file there must match the release's `SHA256SUMS`, unless `FLEDGE_RUNTIME_DIR_UNCHECKED` is set, which uses it unchecked, says so, and reads nothing from GitHub. This is how CI and a contributor build apps on a runtime built locally, at a version that may have no release.
2. **The cache,** `XDG_CACHE_HOME/fledge/runtimes` or `~/.cache/fledge/runtimes`, when its copy matches the release's `SHA256SUMS`. One that doesn't is downloaded again.
3. **A download,** from `FLEDGE_RUNTIME_MIRROR/vVERSION` when set, or else from the release, into the cache, through `Download.save`: locked against a second process downloading the same file, retried on transient failures, given up when it stalls, and kept only once its SHA-256 matches.

The release's `SHA256SUMS` comes from GitHub, never from a mirror: a mirror serves bytes, and the release on GitHub says which bytes the CI run of its commit built and tested. The gem reads it the first time it needs it and keeps it in the cache as `vVERSION/SHA256SUMS`, so a build with its runtime cached reads nothing from the network. A tree can't carry these checksums itself: the CI run that builds the runtimes comes after the commit, and runtime builds aren't reproducible. A Fledge whose version has no release downloads nothing. `Runtimes#at_hand` is the no-network form, for `--from`, which must not download, and reads only a `SHA256SUMS` already in the cache.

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

`tasks/ruby_archive.rb` builds a Ruby archive from source, with `ruby-build`'s pins in `sources.yml`, in place of another project's build, as an archive a platform's `build` can name.

The rest of a runtime build is the same on every platform: compile the launchers with hardening flags and check the result has the protections its platform allows (`RuntimeBuilder::Hardening`); prune what no Ruby code reads, and gems' build leftovers, while keeping every default and bundled gem (`::Pruning`); install `runtime/rubygems/operating_system.rb` as RubyGems' defaults, so the runtime looks for gems only in its gem folder; write `RUBY_DESCRIPTION`; run the license audit; and pack the archive.

`RuntimeBuilder::Key` records everything a build depends on (the pins, the launcher's sources, the build tasks, the toolchain's versions), and a build whose key matches the last one reuses its runtime, saying so; a mismatch names what changed.

## The tasks

| Task | What it does |
| - | - |
| `rake runtime[PLATFORM]` | builds this computer's runtime, or PLATFORM's (such as `android` on a Mac or Linux), into `tmp/runtime` |
| `rake runtime:prove[PLATFORM]` | builds the runtime and runs CI's checks of apps built from it, before the push of a runtime change |
| `rake runtime:pin[RUN]` | writes `lib/fledge/SHA256SUMS` from the runtimes a CI run built, before a release is tagged |

## Traps

- **A runtime builds only on the platform it is for,** except Android's.
- **A runtime's glibc floor is 2.28.** The Linux build names any of the runtime's files that needs a newer glibc, since every app built on that runtime would inherit the need.
- **Pins move together.** A Ruby pin appears in several places; `runtime/upstreams.yml` says which pins each upstream moves, and [Project tools](project-tools.md) moves them.
- **Every Ruby Fledge builds is one snapshot of Ruby's master.** Until Ruby 4.1.0, `musl-ruby.ruby`, `mobile.ruby-ios`, `mobile.ruby-android`, and `ruby-build.ruby` hold the same URL and SHA-256, because a phone's parity and ruby/spec checks compare its Ruby with a desktop's and refuse two revisions; `tasks/ruby_snapshot.rb` moves them together, and tests fail when they differ. The Ruby ABI version of a snapshot, the folder name in `lib/ruby` and `extensions`, changes between revisions, and Ruby refuses a compiled gem built for another one (`incompatible ABI version of binary`), so an example that locks a precompiled 4.1 gem fails to start on a runtime that moved past it: examples compile such gems from source (`examples/lota_pop`).
- **`SHA256SUMS` is one release's.** Every line is one of that release's assets; `rake runtime:pin` writes them all, and a hand-edited line breaks every build of that platform.

## What this part doesn't do

- Build a runtime during `fledge build`. Developers never compile Ruby.
- Use the developer's Ruby, or a Ruby on the computer the app runs on.
- Change a released runtime. A fix is a new release.
