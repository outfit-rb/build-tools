# License audit

Every app carries a runtime, so a runtime's licenses are every app developer's. Fledge's policy is that a runtime carries no obligation beyond keeping its notices: no GPL or AGPL code, and LGPL code only as a separate library a person can replace, with its source published beside the runtime. The license audit enforces that on each runtime as it is built, and writes the notices and the SBOM the release publishes. It never judges an app's gems, which are the developer's choice.

## The pieces

| Piece | Role |
| - | - |
| `runtime/licenses.yml` | the license map: each component of every runtime, the files that belong to it, its SPDX license expression, its notice text, and how it is linked; plus each platform's system libraries and the byte signatures that find a component compiled into another file |
| `runtime/audited.yml` | what the audit found in each platform's runtime, generated: each gem's license, the files it accounted for, and what it found embedded |
| `LicenseAudit` | audits one runtime tree for a platform: owns every file by its most specific component, reads compiled files' needs, and applies the policy |
| `LicenseAudit::Inventory`, `::Component`, `::Binaries` | the files and their owners; one component; what each compiled file needs and what is compiled into it |
| `LicenseAudit::Policy`, `Fledge::LicensePolicy` | categorizes an SPDX expression, taking the least restrictive alternative of an `OR` and the most restrictive part of an `AND`, and says what each category requires |
| `LicenseAudit::CopyleftText` | finds copyleft license text in files, such as inside a cached gem, which must have been reviewed |
| `LicenseAudit::Notices`, `::Spdx`, `::SourceBundle` | write the runtime's `NOTICES`, its SPDX SBOM accounting for every file and link, and the bundle of LGPL components' sources and build instructions |
| `LicenseAudit::Report`, `::Violation`, `::Failure`, `::CLI` | the result, each breach of the policy, and the command CI runs |
| `LicensingPage` | writes `docs/reference/licensing.md` and `runtime/audited.yml` from every platform's runtime |
| `.github/workflows/licensing-record.yml` | once a run of CI on trunk passes, pushes the `audited.yml` that run wrote, and the page written from it, when trunk's differ (`.github/scripts/licensing-record.sh`) |

## The categories

`LicensePolicy` puts every license in one of five categories, from least to most restrictive:

| Category | Licenses | What a runtime may do with it |
| - | - | - |
| notice only | MIT, BSD, Apache-2.0, ISC, Zlib, Ruby, PSF-2.0, the Unicode licenses, and the rest of `NOTICE_ONLY` | anything, keeping its notice |
| file level | MPL-2.0, EPL-2.0 | ship its files unmodified, with its notice |
| source offer | CPL-1.0 | ship it with its source published |
| shared library | the LGPL versions | ship it only as its own shared library, which nothing of Fledge's links, with its source and how to replace it |
| forbidden | everything else, GPL and AGPL included, and any expression the policy can't read | nothing: the audit fails |

A license `WITH` an exception the policy lists (the GCC runtime exception, Bison's, LLVM's) is notice only.

## What the audit refuses

- A file no component owns, or a compiled file its component doesn't list.
- A library a compiled file needs that neither the system nor the runtime provides.
- LGPL code inside another file, found by its byte signatures (`libxcrypt` linked into `bin/ruby`, say), or an LGPL library linked into the launcher or any binary whose source isn't published.
- A component whose license asks for its source, without the source published.
- A gem in the runtime under a forbidden license, one that declares none, or a cached gem holding copyleft text nobody reviewed.
- A CA bundle that isn't the one its entry pins, and a component whose version changed from the pin.
- On macOS, a Mach-O file that needs a newer macOS than the floor, or declares none.

The audit runs inside every runtime build, so a runtime that breaks the policy is never archived, and runs again on each platform's archive when `docs/reference/licensing.md` is regenerated.

## Traps

- **Add the component first.** A new library in a runtime fails the audit until its entry in `licenses.yml` lists its files, license, and notice. Write the entry before the pin in `sources.yml`.
- **Generated files are generated.** `docs/reference/licensing.md` and `runtime/audited.yml` say so in their headers; change `tasks/licensing_page.rb` or the map, and regenerate with `rake licensing[DIR]`. When a change to what a runtime holds leaves them behind on trunk, CI writes them, as the next trap says.
- **Trunk's record trails the runtimes.** Only CI builds every platform's runtime, so a commit that changes what a runtime holds, such as a pin's move, can't carry the record of it, and a run that failed for that would be red with nothing to fix or revert. So each run of CI writes the record and the page from the runtimes it built or took, in its `release-files` job, and fails only when a runtime breaks the policy or the page can't be written. Cutter's release job publishes the page that run wrote, so no release rests on trunk's copy. Once a run on trunk passes every job, `licensing-record.yml` writes the page from that run's `audited.yml` on trunk's tip, since a later commit may have changed the map or the page's prose, and pushes the two files in a separate commit when they differ.
- **The record's commit starts no run.** `licensing-record.yml` pushes with its run's token, and GitHub starts no workflow for a push made with that token, so the commit can't start a chain of runs; the next push's run checks it with the commits before it. The release's GitHub App could push too, but its push would start a full run of CI for two generated files. GitHub also starts no run of `licensing-record.yml` when a run that a workflow's token started ends, such as the run of Cutter's version commit; that run takes its runtimes from its parent's run, whose end started one already. When Cutter writes its version commit on a record's commit, which has no run, `tasks/version_commit.rb` steps past the records to the commit before them and takes that commit's run as the proof, since a record changes no file a check reads but the record, which every run writes again; past more records than the plan job checks out (`VersionCommit::HISTORY`), the version commit's run does all its work.
- **An older run never writes over a newer record.** Runs end out of order, as a run attempted again does. `licensing-record.sh` puts the commit whose run's runtimes the record describes in the `Audited-commit` trailer of the record's commit, and writes nothing from a run of a commit that comes before the one in trunk's newest such trailer.
- **A rebase can meet the record's commit.** A person whose push GitHub refuses because such a commit reached trunk first rebases as after any other. The two files conflict only with a commit that changes them too: take trunk's `runtime/audited.yml`, and run `bundle exec rake licensing` to write the page from it. The pin watch starts each try from trunk's new tip, so it never meets one.
- **The notices describe the runtime alone.** They say so, and point at the source bundle of each release that publishes the runtime, with VERSION in its name, since a runtime holds no version of Fledge's ([Runtimes](runtimes.md)); an app's gems and code are the developer's to give notices for.

## What the audit doesn't do

- Judge the gems an app depends on. `fledge build` ships a gem whatever its license.
- Give legal advice. `docs/reference/licensing.md` cites the licenses' sections and says to ask a lawyer.
