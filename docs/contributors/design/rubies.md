# Rubies

A ruby is what a release of rubies, such as one of outfit-rb/builds', publishes for one platform: CRuby built from Ruby's source, with Outfit's patches for that platform, as a folder that works from wherever someone unpacks it, with its notices. On macOS, Linux, and Windows it is a folder with `bin/ruby`, Ruby's library, and its gems. On iOS it is `OutfittedRuby.xcframework`, and on Android `OutfittedRuby.aar`: Ruby as a library, for a program that embeds it. This document maps how the pieces that build, check, and release a ruby fit together.

## From pins to a release

| Step | Where |
| - | - |
| Every input, by version and SHA-256, Ruby's source as one pin | `inputs/sources.yml`, moved by the pin watch (`inputs/upstreams.yml`, `tasks/pin_watch.rb`, `tasks/pin_move.rb`), or a caller's ([What a caller declares](#what-a-caller-declares)), moved by `pins.yml` ([How a caller's pins move](#how-a-callers-pins-move)) |
| Outfit's changes to Ruby's source, as a series per platform for each line of Ruby | the `patches` submodule, outfit-rb/patches, or a caller's, applied by `RubyBuilder::Patches` |
| Building one platform's ruby on a computer of that platform | `RubyBuilder` (`tasks/ruby_builder.rb`), with a recipe per system: `Darwin`, `Linux`, `Musl`, `Windows`, `IOS`, and `Android` under `tasks/ruby_builder/` |
| Auditing its licenses, and writing its notices, SBOM, and the source of its LGPL libraries | `LicenseAudit`, against `inputs/licenses.yml` ([License audit](license-audit.md)) |
| Naming the files a release publishes | `ReleaseName` (`tasks/release_name.rb`) |
| Checking the ruby with all of ruby/spec | `RubySpec` (`tasks/ruby_spec.rb`) |
| Building every platform in the CI of a repository that releases rubies, and gathering the release's files | `.github/workflows/rubies.yml`, `tasks/release_files.rb` |
| Releasing the rubies | setdef/Cutter's workflows, from that repository's CI |
| Keeping an issue for each ruby a caller's release leaves out | `.github/workflows/ruby-issues.yml`, `tasks/ruby_issues.rb` ([A release of each ruby that built](#a-release-of-each-ruby-that-built)) |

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
- **Ruby's source can come from the caller's run.** Ruby serves only the newest day's snapshot, so no URL serves a tarball of an older revision of master, such as the newest one before a change that breaks a build. A caller that needs one makes it with Ruby's `tool/make-snapshot` in a job before its call, uploads it as an artifact, and gives the artifact's name and the tarball's SHA-256 as `source` and `source-sha256`. Each job downloads the artifact, and `tasks/ruby_snapshot.rb take` moves the Ruby pin to it and copies it into the download cache (`DownloadCache#add`), in the folder of that SHA-256, under the name of the pin's URL. Every reader of the Ruby pin (the builder and the ruby/spec check, in the containers the cache is bound into too) then finds it as it finds any pinned download, and checks its SHA-256 again, so none of them changes. A pin of a local path or a `file:` URL would need a change to each reader, and a container sees the workspace under another path.
- **The SHA-256 is the making job's.** A SHA-256 each job computed from what it downloaded would check nothing; the making job's covers the artifact's trip between jobs.
- **`inputs/openssl/` and `inputs/upstreams.yml` stay this repository's.** OpenSSL's Configure target for ARM64 Windows is part of the build code (`RubyBuilder::WindowsRuby`), and no build reads the pin watch's list of upstreams: `pins.yml` reads it from this repository's checkout.

## This repository's CI and releases

This repository's CI builds no ruby. It runs the gate on each push, and setdef/Cutter releases the commit whenever the gate passed and `CHANGELOG.md` lists something new. A caller pins a release by its commit, in the `uses:` line that calls `rubies.yml` or `snapshot.yml` and in that call's `ref`.

- **The callers build every platform, so this repository's CI doesn't.** Building every ruby takes a runner of each of nine platforms, and a ruby that failed on one would hold back each release of the code that the other eight build with. outfit-rb/builds-dev builds Ruby's master each day with the commit of this repository it pins.
- **The gate reads the workflows and runs none of them.** actionlint checks `rubies.yml` and `snapshot.yml`, and shellcheck each of their `run:` scripts and the shell scripts under `.github/scripts/`. A change to how a ruby builds is proven before the push by building that ruby with `rake ruby` on each platform the change reaches, as `bin/check` says.
- **A release publishes no file.** A caller runs the workflows from this repository at a commit, never from a download, and GitHub attaches the tagged tree to every release.

## How a caller's pins move

`pins.yml` is the pin watch of a repository that calls `rubies.yml`, which calls it on a daily schedule. Its job runs `.github/scripts/pin-watch.sh`, as this repository's `pin-watch.yml` does, with this repository checked out at the release the caller pins and the caller's trunk in `.caller`. The tasks take `--caller .caller`: they read the caller's `inputs/sources.yml` and `inputs/licenses.yml`, read this repository's `inputs/upstreams.yml`, and commit in the caller's checkout. So the code and the list of upstreams that move a caller's pins are those of the release that builds them.

- **The pin of outfit-rb/build-tools moves before the other pins.** A release of this repository can add a version of a library that the build code builds, so the caller's CI should build each move after it with that release. `tasks/tools_pin.rb` moves the commit in every `uses:` line that calls one of this repository's workflows, and in each `ref:` beside it, to the commit of the newest release's tag, with the release's version as a comment. The run's other moves still come from the tasks and list of upstreams of the release the run started at, and the next day's run uses the release the pin moved to. That is safe as long as each release builds every version the release before it in its line built.
- **The pin moves only to a release, and only within its line.** The watch moves the pin to a tag's commit, never to trunk's tip, and never moves a pin of a commit of no release to a release that comes before that commit (GitHub's compare). Cutter raises a release beyond the pin's line, `0.2.0` after `0.1.x` or `2.0.0` after `1.x`, for a breaking change, which changes what a caller declares, so the watch tells of it and fails, and a person moves the pin.
- **The job pushes with a token of the caller's GitHub App, since the run's token can't move that pin.** GitHub refuses a push that changes a workflow to any token without the workflows permission, which a run's token never has. The callers already have such an App for setdef/Cutter's release workflow, so `pins.yml` takes the same three settings Cutter's does (`app-id`, `app-environment`, and the secret `app-private-key`), and no caller keeps a second key. Its job declares the environment that holds the key, as Cutter's release job does, so that a job of no other workflow, and no run from a ref the environment's rules leave out, can read it. GitHub starts the caller's CI for a push made with an App's token, which it doesn't for the run's token, so `pins.yml` starts no CI itself.
- **The job pushes every run's moves with the App's token, not only a run that moves this repository's pin.** A run pushes all its moves at once, so any run that moves this repository's pin needs the App's token for the whole push. With that token for every run, `pin-watch.sh` pushes one way and GitHub starts the caller's CI one way, where a push with the run's token would need a `workflow_dispatch` to start CI.
- **GitHub's action `actions/create-github-app-token` mints the token, and no code of this repository does.** Cutter mints its token in Ruby, and only in a run that turns out to need it. `pins.yml` needs one before `.github/scripts/pin-watch.sh` starts, so a step of the job can mint it, and the action asks for a token for the one repository and the two permissions the step lists, masks the token in the log, and revokes it when the job ends. Minting it in this repository's code would mean signing the App's JSON web token here, with the key in a process of this repository's, and carrying that code. The step runs after the setup, so that no gem's install code runs while the token exists, and `actions/checkout` keeps the token for git in a file of the runner's, never in a command's arguments.
- **A pin whose version this repository's own files name follows this repository's pin.** `mise.toml`'s Rust builds the Android ruby, so with a caller's pin of Rust ahead of it, that build's license audit would fail. For an upstream whose entry has `also` (or `release`'s `also`), the watch moves a caller's pin to the version this repository's pin holds at that release, and asks the upstream nothing (`PinWatch.coded?`). This is why this repository still watches its own pins: its move rewrites those files, and the callers' pins reach that version with its next release.
- **A caller's move writes only the caller's files.** The caller holds none of the files that `also`, `fixtures`, and `verified` list, so its entries lose them (`PinWatch.calling`), and its moves write `inputs/sources.yml`, `inputs/licenses.yml`, and its changelog. The caller's pins live in `inputs/`: `pins.yml` takes no `pins` input, as `rubies.yml` does.
- **Holds come from the caller's history.** `inputs/upstreams.yml`'s list of holds is this repository's trunk's, so for a caller `tasks/pin_hold.rb` reads only the caller's reverts and writes their holds into the run's copy of the list, and nothing commits it. The issues for holds open in the caller's repository.
- **A caller's moves pass no gate before the push.** A caller has no gate, so each move passes only `tasks/pin_check.rb` (each new download against its SHA-256, and the license map's entries), and the caller's CI builds it.
- **A caller whose rubies are built from the day's snapshot keeps the watch off Ruby's pin.** `snapshot.yml` moves what such a caller's rubies are built from, so when the caller gives `pins.yml` its `snapshot`, the watch leaves the upstream `ruby` (`--leave ruby`): a move of a pin that no build of that caller reads would write a changelog entry for a Ruby that no release holds.

### Traps

- **A move of this repository's own pins writes nothing in `CHANGELOG.md`,** so Cutter releases it only with the next change that does. Until then, a caller's pin that follows this repository's, such as Rust's, waits.
- **No build cop reverts a caller's move.** A move that turns a caller's trunk red stays until a person reverts it, and the revert then holds the release back.
- **The App's token lasts an hour from when the job mints it.** The job's `timeout-minutes` of 60 ends every run before then; a longer timeout would let a slow run's push fail on an expired token.
- **The job runs only from a ref that the environment's deployment rules allow.** The schedule runs on `trunk`, so the rules have to allow it, and a run started by hand on a branch they leave out fails without running a step.
- **Two scheduled workflows push to a caller's trunk.** The pin watch starts over on trunk's new tip when a push loses the race, up to three times, but `snapshot.yml`'s job pushes once and fails, so a caller schedules the two hours apart.

### What it doesn't do

- Move a caller's submodule of outfit-rb/patches.
- Move a caller's pins past what the release it pins can build, or a caller that pins this repository by anything but a commit in its `uses:` lines.

## A release of each ruby that built

outfit-rb/builds releases nothing until every ruby builds and passes ruby/spec, since a release that left a platform out would take that platform from its users. outfit-rb/builds-dev releases a ruby of Ruby's master each day, and one ruby that Ruby's master broke would keep every other out of the day's release. So `rubies.yml` takes `report-failures`, and a caller chooses: without it, a ruby that fails fails its job; with it, that job succeeds with a record of what failed, the release holds each other platform's ruby, and `ruby-issues.yml` keeps the failure in an issue.

- **setdef/Cutter releases nothing unless every job of the run succeeded.** Its release step reads every job of the run, not only the jobs its `needs:` lists, and counts a job whose conclusion is anything but `success` as one that didn't pass. So a ruby that fails can't fail its job, or any other job, in a run whose release holds the rest. The build and the check run under `continue-on-error`, which leaves the job's conclusion `success`, and every later step tests their outcomes, since `success()` still holds after such a step fails.
- **Only the build and the check are a ruby's failures.** Every other step, from the checkout to the upload of the ruby or of its record, still fails the job, and the job's failure holds the whole release, as it did before. A step there that fails is a fault of this repository's code or of the runner, not of one platform's ruby, and a ruby whose upload failed was built and still isn't released. The build includes applying Outfit's patches and the license audit, so a patch that no longer applies to Ruby's master is a ruby's failure too.
- **The record travels as an artifact, and a second workflow files the issue.** A job of a called workflow can't ask for a permission that its caller's job doesn't grant, and GitHub refuses the whole run when one does, so a build job that filed its own issue would make every caller of `rubies.yml` grant `issues: write`, outfit-rb/builds included, which files none. The build jobs also run Ruby's master and every gem it bundles, and no token that writes issues should be within their reach. `ruby-issues.yml` runs none of that code, and only the caller that calls it grants the permission.
- **`ruby-issues.yml` runs after the release, so it closes an issue only for a ruby a release holds.** A run can build a ruby and still release nothing: its changelog lists nothing new, or another job failed. The task reads the published release's files from GitHub by the tag that Cutter's job gives, rather than the run's artifact, which holds every ruby and weighs gigabytes. A job that needs Cutter's release job is not one that Cutter checks, so the issues job turns the run red when it can't keep the issues, after the release has gone out.
- **The release's files are checked by the platform's job, not by each ruby.** A glibc platform's job builds its default and copyleft rubies together, and uploads both or neither. A platform with some of its files and not all, such as an archive without its notices, still stops the release, since publishing it would publish a ruby without its license texts.
- **An issue is found by its title among the open issues,** as the vulnerability watch finds its issues, so no label or hidden key has to survive a person's edit. A failure while the issue is open becomes a comment, which keeps each run's failure in order; once a person closes the issue while the ruby still fails, the next failure opens another, since nobody watches a closed issue.
- **The record holds the end of the step's output,** which the step writes to a file through `tee` as well as to the log. The failure that stopped a build is usually in its last lines, as a compiler's error or a patch that doesn't apply is, and the run's log, which the issue links, has the rest. A job's log can't be read from the API until the job ends.

### Traps

- **A caller that sets `report-failures` and doesn't call `ruby-issues.yml` leaves a ruby out of its release,** and only the run's artifact and the step's log show it. The two go together, and `rubies.yml` can't see whether its caller calls the other.
- **If no ruby builds,** the release's files job fails: a release of no ruby is no release, and the check finds no platform's files.

## Why a build is shaped this way

- **Each ruby builds on a computer of its platform.** `RubyBuilder#call` refuses any other host, but for Android's ruby, which the NDK builds on x86_64 Linux or on a Mac (`RubyBuilder::Mobile::PLATFORMS`). A cross-built ruby would be checked nowhere it runs.
- **The license audit runs inside the build.** A ruby that breaks the license policy is never archived, so no later step can publish one.
- **A build is reused only when its inputs match.** `RubyBuilder::Key` records everything a ruby is built from, and a build whose key matches the last one reuses its archive and says so; a mismatch names what changed. `RubyBuilder::BuiltRuby` keeps the Ruby that a glibc Linux build compiled, so that the platform's copyleft ruby unpacks it instead of compiling the same inputs again.
- **Nothing in a ruby carries Outfit's version.** Its files are named for the version of Ruby it holds, its notices give the commit that built it, and its top folder is named for its platform alone. So the same ruby can ship unchanged in every release whose inputs are the same.
- **The specs come from Ruby's tarball.** `spec/ruby` and `spec/mspec` there are the ones Ruby's maintainers keep in step with that Ruby, so a move of Ruby's pin moves the specs, and nothing pins them apart.

## Copyleft rubies

A glibc Linux platform has a copyleft ruby beside its default one, built whole in a separate work folder and published under separate names (`ReleaseName::COPYLEFT`, `RubyBuilder.released`). Both include the components `inputs/licenses.yml` lists for their platform, libxcrypt among them as the separate shared library `lib/libcrypt.so.2`. A Windows platform can build one, and no release publishes it.

## Traps

- **A pin of Ruby's source from the caller's run holds a URL that serves no tarball.** The URL is Ruby's repository at the revision, the license map's download for Ruby and where the source came from; a build that doesn't find the tarball in the download cache downloads that page, and fails on its SHA-256.
- **The name of the caller's artifact of Ruby's source can't begin with `ruby-` or `unreleased-`.** The release's files job gathers every artifact whose name begins with `ruby-` as a build's, and the check of the release's files would fail on the tarball; `ruby-issues.yml` reads every artifact whose name begins with `unreleased-` as a build job's record, and `tasks/ruby_issues.rb` refuses a file that is none.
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
