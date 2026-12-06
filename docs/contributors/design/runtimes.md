# Runtimes

A runtime is the part of an app Fledge doesn't build per app: a relocatable CRuby with its standard library and default and bundled gems, Fledge's launchers, the tools a build needs on that platform, and the notices of everything in it. Fledge's CI builds one per platform from pinned inputs, and the release publishes them; the gem pins each by SHA-256 and downloads the one it needs (ADR 093). This document maps both halves: building runtimes in `tasks/`, and finding them in `lib/`.

## Where fledge build finds a runtime

`Runtimes#archive(platform)` answers a path to the platform's archive, `fledge-runtime-VERSION-PLATFORM.tar.gz`. The name is the one the pins hold for that platform; with no pin, it is the name this Fledge's version builds:

1. **`FLEDGE_RUNTIME_DIR`,** when set, is the only place it looks. A file there must match the pin, unless `FLEDGE_RUNTIME_DIR_UNCHECKED` is set; one with no pin is used, and said to be unchecked. This is how a contributor builds apps on a runtime built locally.
2. **The cache,** `XDG_CACHE_HOME/fledge/runtimes` or `~/.cache/fledge/runtimes`, when its copy matches the pin. One that doesn't is downloaded again.
3. **A download,** from `FLEDGE_RUNTIME_MIRROR/vVERSION` when set, or else from the release, where VERSION is the one the name carries (`Runtimes.release_folder` is the one place a name maps to its release), into the cache, through `Download.save`: locked against a second process downloading the same file, retried on transient failures, given up when it stalls, and kept only once its SHA-256 matches.

The pins are `lib/fledge/SHA256SUMS`, one release's `sha256sum` output, shipped in the gem. A Fledge that pins nothing for a runtime refuses to download it. `Runtimes#at_hand` is the no-network form, for `--from`, which must not download.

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

`runtime/sources.yml` pins every input by version and SHA-256, and says which build of Ruby each platform starts from:

| Platforms | Ruby from | Built by |
| - | - | - |
| `arm64-darwin`, `x86_64-linux`, `aarch64-linux` | Ruby's source, compiled in the Runtime job, on a Mac and in a manylinux_2_28 image pinned by digest, with pinned OpenSSL, libyaml, libffi, and zlib (`build: fledge`, no `url`) | `RuntimeBuilder::Darwin` and `::Linux`, through `::Unix` and `RubyArchive` |
| `x64-mingw-ucrt` | Ruby's source, compiled in a pinned MSYS2's UCRT64 environment, with OpenSSL, libyaml, libffi, and zlib built from their pins (`build: fledge`) | `RuntimeBuilder::Windows` and `::WindowsRuby`, on Windows, with llvm-mingw for the launchers |
| `aarch64-mingw-ucrt` | RubyInstaller's head build, checked against RubyInstaller's signing key, and kept as an asset of a Fledge pre-release | `RuntimeBuilder::Windows`, on a Unix host with llvm-mingw for the launchers |
| `x86_64-linux-musl`, `aarch64-linux-musl` | Ruby's source, compiled in an Alpine image pinned by digest, with pinned OpenSSL, libyaml, libffi, and zlib | `RuntimeBuilder::Musl` |
| `ios`, `android` | Ruby's source, cross-compiled | [Phone runtimes](phone-runtimes.md) |

Until Ruby 4.1.0 is released, the Rubies Fledge builds from source take a day's snapshot of Ruby's master, so that Fledge and the apps built with it meet what Ruby changes before 4.1.0 as it changes, and get its fixes, rather than at the next release. `musl-ruby.ruby` takes one now. Each phone's pin, `mobile.ruby-ios` and `mobile.ruby-android`, takes the same one with the desktop runtime its parity and ruby/spec compare it with (the Mac's for iOS, `x86_64-linux`'s for Android), since those checks compare two builds of one Ruby, and `ruby-build.ruby` with the first of those desktops. Ruby publishes a snapshot every day at one URL, which serves only the newest, so Fledge keeps the snapshot it pins, unchanged, as an asset of a pre-release in its repository, `inputs-ruby-master-YYYYMMDD-REVISION`, which nobody deletes, and the pin holds that copy's URL and SHA-256, as the Windows pins do for RubyInstaller's head build. A pin of the rolling URL would fail its SHA-256 the next day, and GitHub's archive of a commit has no generated `configure` and none of the bundled gems' `.gem` files, so a build would need autoconf and would download the gems unpinned. The pin's `version` is the Ruby's version, `4.1.0-dev`, which a later snapshot keeps, and its URL holds the day and revision. A build from source keeps the bundled gems that the source's `gems/bundled_gems` lists (`Pruning.bundled_gems`), not `ruby.bundled_gems`, which lists the prebuilt Rubies', so a gem that Ruby's master adds stays. `runtime/upstreams.yml` lists a snapshot's pin as unwatched, since no upstream listing orders snapshots; `tasks/ruby_snapshot.rb` reads the day's.

`tasks/ruby_archive.rb` (`RubyArchive`) builds a Ruby for macOS and glibc Linux from source, with `ruby-build`'s Ruby pin and `musl-ruby`'s library pins, as an archive for developers. A macOS or glibc Linux platform whose Ruby pin has no `url` (`build: fledge` alone) builds the same Ruby inside its runtime's build, in the Runtime job (`Unix#unpack_ruby`), and the runtime copies it as it would copy an unpacked archive. Fledge builds that Ruby rather than take another project's prebuilt one, so that a fix in Ruby, or in a library compiled into it, reaches the runtimes when Fledge moves a pin, and not when another project builds again; it builds it in the Runtime job, so that a move of any of those pins, a daily one of Ruby's master included, reaches the runtimes with no archive published first. The runtime keeps the headers and static libraries of the OpenSSL and libyaml built for that Ruby, for gems to compile against, as the musl runtimes keep theirs.

That Ruby finds CA certificates as jdx/ruby's Ruby does (`RuntimeBuilder::SystemCertificates`, ported from jdx/ruby): OpenSSL's default file and folder are the computer's (the first of `/etc/ssl/certs/ca-certificates.crt`, `/etc/pki/tls/certs/ca-bundle.crt`, `/etc/ssl/ca-bundle.pem`, and `/etc/ssl/cert.pem` it can read), and `openssl.rb` sets `SSL_CERT_FILE` to the bundle in `libexec/cert.pem` only on a computer with none of them. `JDX_RUBY_SSL_CERT_FILE` and `JDX_RUBY_SSL_CERT_DIR` keep their meaning, so an app trusts what it trusted under jdx/ruby's Ruby. The musl and phone runtimes keep rv-ruby's rule instead (`RuntimeBuilder::Certificates`), which reads the bundle first.

The manylinux_2_28 image has no Ruby, so a pinned Ruby that needs only glibc 2.17, `sources.yml`'s `manylinux-ruby`, runs the builder there and is the `baseruby` of a Ruby built there. Nothing of it ships.

A Windows platform whose Ruby pin has no `url` builds its Ruby from the same pins, as Ruby's DLL, on Windows of the same architecture (`RuntimeBuilder::WindowsRuby`, `RubyBuild::Shared`), inside an MSYS2 the build unpacks into its build folder from `sources.yml`'s `msys2` pins: MSYS2's base system and the packages of its UCRT64 environment for x64 and its CLANGARM64 environment for ARM64, each checked against its SHA-256 and its signature (`RuntimeBuilder::Msys2`). pacman never runs, and no MSYS2 already on the computer takes part, so the compilers are the pins on every computer. Ruby's extensions link OpenSSL, libyaml, libffi, and zlib statically, so the build refuses a file of that Ruby that imports a DLL other than Windows' and Ruby's. OpenSSL's compiled-in folders, where it reads its configuration file, are `C:\Program Files\Common Files\SSL`, which only an administrator can write to: a MinGW build otherwise takes them from the build folder, and `/etc/ssl` there means `C:\etc\ssl`, which any user can make. A gem compiled from source against MSYS2's zlib or libffi imports `libz-1.dll` or `libffi-8.dll`, so the runtime copies those two from the same MSYS2 into `ruby\bin\ruby_builtin_dlls`, which the launcher adds to Windows' DLL search. The launchers and `ruby.exe` compile with llvm-mingw, from its build for Windows. That Ruby keeps its CA bundle where RubyInstaller's keeps one, `lib\ruby\ABI\etc\ssl\cert.pem`, and its `openssl.rb` points OpenSSL at it, unless `SSL_CERT_FILE` holds another file's path, through the variable `RuntimeBuilder::Certificates` renames (`RuntimeBuilder::WindowsRuby::Certificates`), so an app unpacked anywhere, by a person who is not an administrator, finds its certificates. That Ruby takes two edits of Ruby's source. Ruby on Windows reads its command line as UTF-8 and then converts the script's name to the locale's encoding, which is the console's code page under a console, with "?" for every character that code page lacks, so an app unpacked into a folder named outside it would not start; `RubySource.ruby_c_script_name` keeps such a name UTF-8, and converts any other as before. Ruby makes its own `$LOAD_PATH` entries with no encoding and converts them from UTF-8 the same way, so an entry the code page cannot hold kept no encoding, and Bundler could not join it with a UTF-8 path; `RubySource.ruby_c_load_path` gives such an entry UTF-8.

The rest of a runtime build is the same on every platform: compile the launchers with hardening flags and check the result has the protections its platform allows (`RuntimeBuilder::Hardening`); prune what no Ruby code reads, and gems' build leftovers, while keeping every default and bundled gem (`::Pruning`); install `runtime/rubygems/operating_system.rb` as RubyGems' defaults, so the runtime looks for gems only in its gem folder, and, when the Ruby is RubyInstaller's, loads its DLL setup; write `RUBY_DESCRIPTION`; run the license audit; and pack the archive.

`RuntimeBuilder::Key` records everything a build depends on (the pins, the launcher's sources, the build tasks, the toolchain's versions), and a build whose key matches the last one reuses its runtime, saying so; a mismatch names what changed.

## The tasks

| Task | What it does |
| - | - |
| `rake runtime[PLATFORM]` | builds this computer's runtime, or PLATFORM's (such as `android` on a Mac or Linux), into `tmp/runtime` |
| `rake runtime:prove[PLATFORM]` | builds the runtime and runs CI's checks of apps built from it, before the push of a runtime change |
| `rake runtime:pin[RUN]` | writes `lib/fledge/SHA256SUMS` from the runtimes a CI run built, before a release is tagged |

## Traps

- **A runtime builds only on the platform it is for,** except Android's, and Windows' when its Ruby is RubyInstaller's, which cross-compiles on the Unix hosts llvm-mingw is pinned for.
- **A runtime's glibc floor is 2.28.** The Linux build names any of the runtime's files that needs a newer glibc, since every app built on that runtime would inherit the need.
- **Pins move together.** A Ruby pin appears in several places (`ruby`, `mobile.ruby-ios`, `mobile.ruby-android`, `musl-ruby.ruby`, `ruby-build.ruby`), and `runtime/licenses.yml`'s Ruby entries hold each one's revision; `runtime/upstreams.yml` says which pins each upstream moves, and [Project tools](project-tools.md) moves them.
- **`SHA256SUMS` is one release's.** Every line is one of that release's assets; `rake runtime:pin` writes them all, and a hand-edited line breaks every build of that platform.

## What this part doesn't do

- Build a runtime during `fledge build`. Developers never compile Ruby.
- Use the developer's Ruby, or a Ruby on the computer the app runs on.
- Change a released runtime. A fix is a new release.
