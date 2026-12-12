# License audit

Every program that carries a ruby Outfit publishes passes the ruby's licenses on to whoever receives it. [`licensing.md`](../licensing.md) rules which licenses each of a platform's two rubies may hold: the default ruby, only licenses ruled "both", and the opt-in ruby, those and licenses ruled "opt-in only". The license audit holds each ruby to those rulings as it is built, and writes the notices and the SBOM the release publishes. It never judges the gems installed into a ruby later, which whoever installs them chooses.

## The pieces

| Piece | Role |
| - | - |
| `inputs/licenses.yml` | the license map: each component of every ruby, with its files, its SPDX license expression, its notice text, and how it is linked; plus each platform's system libraries and the byte signatures that find a component compiled into another file |
| `LicenseAudit` | audits one ruby's folder for a platform, its default ruby or its opt-in ruby: owns every file by its most specific component, reads compiled files' needs, and applies the policy |
| `LicenseAudit::Inventory`, `::Component`, `::Binaries` | the files and their owners; one component; what each compiled file needs and what is compiled into it |
| `LicenseAudit::Policy`, `Outfit::LicensePolicy` | categorizes an SPDX expression by `licensing.md`'s rulings, taking the least restrictive alternative of an `OR` and the most restrictive part of an `AND`, and says which rubies each category may be in and what it requires there |
| `LicenseAudit::CopyleftText` | finds copyleft license text in files, such as inside a cached gem, which must have been reviewed |
| `LicenseAudit::Notices`, `::Spdx`, `::SourceBundle` | write the ruby's `NOTICES`, its SPDX SBOM accounting for every file and link, and the bundle of LGPL components' sources and build instructions |
| `LicenseAudit::Report`, `::Violation`, `::Failure`, `::CLI` | the result, each breach of the policy, and the command CI runs |

## The categories

`LicensePolicy` puts every license in one of six categories, from least to most restrictive. Each license in the first five is one `licensing.md` rules on, so the policy's lists change only when that file does.

| Category | Licenses | Rubies | What a ruby may do with it |
| - | - | - | - |
| notice only | the licenses ruled "both": MIT, BSD, Apache-2.0, ISC, Zlib, Ruby, PSF-2.0, Unicode-3.0, CDLA-Permissive-2.0, and the rest of `NOTICE_ONLY` | default and opt-in | anything, keeping its notice |
| attribution | CC-BY-2.5 | opt-in | anything, keeping its notice |
| file level | MPL-2.0 | opt-in | ship its files unmodified, with its notice |
| shared library | the LGPL versions | opt-in | ship it as a separate shared library, with its source and how to replace it, or linked into a program whose source, or whose object code, the ruby carries beside the library's source, with how to link the program again |
| source offer | GPL-1.0-or-later, GPL-2.0-or-later | opt-in | ship it with its source published |
| forbidden | every license `licensing.md` doesn't rule on, the AGPL and GPL-3.0 among them, and any expression the policy can't read | neither | nothing: the audit fails |

A license `WITH` an exception `licensing.md` rules "both" (the GCC runtime exceptions, Bison's, LLVM's) is notice only.

- **What a ruby may hold is not what it holds.** The rulings say which rubies may hold a license's code. Which components each ruby holds is `inputs/licenses.yml`'s: an entry with `opt_in: true` describes only what the opt-in ruby holds, and the audit and the source bundle leave it out of the default ruby's (`LicenseAudit.entries`); one with `opt_in: false` describes only what the default ruby holds, such as the GCC runtime of a default ruby built in another image than its opt-in ruby. An entry for the opt-in ruby records a person's judgment that the code improves the ruby enough to be worth its license's burden, which no audit can make.
- **LGPL code linked into a program ships with the rest of that program's object code.** glibc 2.28's aarch64 start code, which GCC links into every program, is LGPL-2.1-or-later with no linking exception, and aarch64-linux's opt-in ruby is built against that glibc, so its `bin/ruby` holds it. LGPL-2.1's section 6(a) asks for the library's source and, for an executable, the rest of it as object code or source, so that its user can link it again with a modified library. The ruby carries glibc's source RPM, `main.o`, which with the ruby's libruby is all of `bin/ruby` that isn't the compiler's or the C library's, in `notices/sources/glibc/relink/bin/ruby/`, and a `BUILD.txt` with the command that links it, which the build runs and checks before it archives the ruby (`RubyBuilder::Linux#relink`). Ruby's source would serve too, but a user would then need Outfit's patches and a whole build of Ruby to make a program of one object file. The audit gives `main.o` to `ruby`, the component that owns `bin/ruby`, whose license is Ruby's, and the policy admits the start code because that component owns the folder (`Policy#relinkable?`). No pin gives `main.o`, so the source bundle a release publishes is a copy of the ruby's `notices/sources/` (`SourceBundle#write`).
- **A license with no ruling fails in both rubies.** `licensing.md` asks for new licenses to be brought to the maintainer, so the audit refuses one rather than guess which ruby it belongs in. A gem whose license has no ruling fails the same way.

## What the audit refuses

- A file no component owns, or a compiled file its component doesn't list.
- A library a compiled file needs that neither the system nor the ruby provides.
- LGPL code inside another file, found by its byte signatures (`libxcrypt` linked into libruby, say), or an LGPL library linked into any binary whose source isn't published and whose object code the ruby doesn't carry beside the library's source.
- A component whose license asks for its source, without the source published.
- In a default ruby, a component or gem under a license `licensing.md` rules "opt-in only".
- A gem in the ruby under a forbidden license, one that declares none, or a cached gem holding copyleft text nobody reviewed.
- A CA bundle that isn't the one its entry pins, and a component whose version changed from the pin.
- On macOS, a Mach-O file that needs a newer macOS than the floor, or declares none.

The audit runs inside every ruby's build, so a ruby that breaks the policy is never archived.

## Traps

- **Add the component first.** A new library in a ruby fails the audit until its entry in `licenses.yml` lists its files, license, and notice. Write the entry before the pin in `sources.yml`.
- **Ruby's `LEGAL` comes from the Ruby source the ruby is built from.** The builder, and the command line for the release's second audit of each ruby, read it from the tarball of Ruby's pin (`RubySource.legal`), and `Notices` writes it under `ruby/` in place of any `LEGAL` in `inputs/notices/ruby/`. A copy kept among the notices drifted from the source it described ([#44](https://github.com/outfit-rb/build-tools/issues/44)), and outfit-rb/builds-dev builds a new commit of Ruby's master each day. So the command line needs that tarball too, from the download cache or from the pin's URL.
- **The notices describe the ruby alone.** They say so, and point at the source bundle of each release that publishes the ruby, with VERSION in its name, since a ruby holds no version of Outfit's; the gems installed into it later, and the programs that carry it, are for others to give notices for.

## What the audit doesn't do

- Judge the gems installed into a ruby later.
- Add to or correct Ruby's `LEGAL`, which is Ruby's to keep.
- Give legal advice.
