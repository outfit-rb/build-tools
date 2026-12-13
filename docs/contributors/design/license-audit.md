# License audit

Every program that carries a ruby Outfit publishes passes the ruby's licenses on to whoever receives it. [`licensing.md`](../licensing.md) rules which licenses each of a platform's two rubies may hold: the default ruby, only licenses ruled "both", and the opt-in ruby, those and licenses ruled "opt-in only". The license audit holds each ruby to those rulings as it is built, and writes the notices and the SBOM the release publishes. It never judges the gems installed into a ruby later, which whoever installs them chooses.

## The pieces

| Piece | Role |
| - | - |
| `inputs/licenses.yml` | the license map: each component of every ruby, with its files, its SPDX license expression, its notice text, and how it is linked; plus each platform's system libraries and the byte signatures that find a component compiled into another file |
| `LicenseAudit` | audits one ruby's folder for a platform, its default ruby or its opt-in ruby: owns every file by its most specific component, reads compiled files' needs, and applies the policy |
| `LicenseAudit::Inventory`, `::Component`, `::Part`, `::Binaries` | the files and their owners; one component; code inside a component under terms of its own, such as each piece of code Ruby's `LEGAL` lists; what each compiled file needs and what is compiled into it |
| `LicenseAudit::Snippet` | another project's code inside one of Outfit's patches or one of this repository's recipes, as the file's SPDX snippet marks it |
| `LicenseAudit::Policy`, `Outfit::LicensePolicy` | categorizes an SPDX expression by `licensing.md`'s rulings, taking the least restrictive alternative of an `OR` and the most restrictive part of an `AND`, and says which rubies each category may be in and what it requires there |
| `LicenseAudit::CopyleftText` | finds copyleft license text in files, such as inside a cached gem, which must have been reviewed |
| `LicenseAudit::Notices`, `::Spdx`, `::SourceBundle`, `::Texts` | write the ruby's `NOTICES`, its SPDX SBOM accounting for every file, link, and license, and the bundle of LGPL components' sources and build instructions; find the text of each license |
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

## A file's license

A file is distributed under the license of the code in it, and the audit finds that code in what it already reads: the component that owns the file, the components compiled into it (each a `STATIC_LINK` in the SBOM), and the parts of a component that reach it. `Report#license_of` joins their expressions with `AND`. Reading a license from each file's text would fail on compiled files, whose comments are gone, and on files whose license is in Ruby's `LEGAL` rather than in the file.

- **A component's package declares its parts' licenses too.** The SBOM's package for Ruby declares Ruby's license and that of every piece of code its `LEGAL` lists that the ruby holds, and the ruby's own package declares every component's.
- **Each license's text comes from `texts`.** The license map lists, by license and exception identifier, the file of the notices that holds each text, or `ruby/LEGAL`. Most texts are already in a folder of notices or in `LEGAL`, which quotes many in full, so a convention such as a file named for each identifier would copy them again; `notices/licenses/` holds only the rest, from SPDX's license list, and the text of each `LicenseRef-`. The audit refuses a ruby under an identifier with no text, so `NOTICES.txt` carries the text of every identifier in the SBOM.

## Ruby's LEGAL

Ruby's `LEGAL` lists the code of others in Ruby's source, each path in brackets, with the terms it comes under. The `legal` of the map's `ruby` entry lists each piece of that code with its license and the files of a ruby it reaches.

- **The code is a part of Ruby's entry, not an entry of its own.** The SBOM's package for Ruby has to declare every license of Ruby's code, and an entry of its own would be a package beside Ruby's. A part also reaches only files its component owns or is compiled into, so its pattern can't give another component's file its license. `win32/win32.c` had an entry of its own, `ruby-win32`, and is now a part.
- **A part is whole files or code compiled in.** `files` are wholly the part's code, such as RubyGems' files under `lib/ruby/ABI/rubygems/`, and take its license in place of Ruby's; `compiled_into` lists the files that hold the part's code beside Ruby's, as Ruby's library holds Onigmo, and the audit adds the part's license to theirs. `library` stands for the files Ruby's entry is compiled into, so no part repeats the patterns of Ruby's library on each platform.
- **A part's license asks for notices at most.** A part ships inside its component's files, so a license that asks for a form to ship in, or for source, would ask it of Ruby's library too. The policy holds a part to notice-only, or attribution in an opt-in ruby.
- **The identifier comes from the terms' own text, not from `LEGAL`'s words.** `LEGAL` says three files are under the "old-style BSD license", and each holds BSD-3-Clause's three clauses; SPDX lists pty.c's terms as `Ruby-pty` and langinfo.c's as `HPND-Markus-Kuhn`. Terms SPDX doesn't list are `LicenseRef-`s, each in `docs/contributors/licensing.md` and the policy.
- **A part only some platforms compile lists those platforms.** configure replaces a function the C library lacks with the file in `missing/`, and digest takes MD5, SHA-1, and SHA-2 from CommonDigest where Apple's SDK has it, so a file's license covers only code it holds. A part may list a path that another part lists too, for another set of rubies, as `missing/crypt.c` does.
- **The audit checks the paths both ways.** It reads the `LEGAL` of the Ruby source the ruby is built from, as the notices do, and fails when `LEGAL` lists a path no part lists, or a part lists a path `LEGAL` doesn't. A new Ruby that adds code under other terms then fails its build until a person maps that code, where a map checked by hand would go stale with each move of Ruby's pin and each day's build of Ruby's master; and a part listing a path `LEGAL` has dropped describes code the ruby no longer holds. Code no ruby holds, such as Ruby's benchmarks, has a part with `why` in place of a license.

## Code adapted in Outfit's patches

A patch of outfit-rb/patches that adapts another project's code marks it as an SPDX snippet, with the code's license and copyright lines, as that repository's `CONTRIBUTING.md` requires. The code reaches the ruby the patch is applied to, and its license may ask for the very copyright notice, as BSD-2-Clause does, so the ruby's notices have to carry it. An entry of the map describes such code as any component compiled into other files: its `embedded` files, with evidence, and its notice. Its `patches` lists the patches that hold it, and the audit reads the snippets of the series the ruby's build applied, the platform's series of the line of Ruby's patches and of OpenSSL's that the pins' versions name, as `RubyBuilder::Patches` applies them.

- **The audit learns from the snippets, not from the files.** A string in a built file can say that code is still there, as an entry's evidence does, but only someone who knows the patch writes that string. The snippet is already the patch author's statement that the code is another project's, so the audit fails every ruby built with a new patch that has one until a person maps that code, as it fails a Ruby whose `LEGAL` lists a new path. The audit can't see code that a patch adapts without a snippet, as it can't see code that `LEGAL` leaves out.
- **The entry that lists a patch has to be present.** `NOTICES.txt` lists only the components a ruby holds, and an entry is not among them when none of the ruby's files holds its evidence, even one that lists the patch; so the audit counts such an entry as none, and fails the ruby rather than let it ship without the notice.
- **The license and the copyright are checked, not only the patch.** The entry has to name each license the snippet gives, and its folder of notices has to hold each of the snippet's copyright lines, the words after `SPDX-SnippetCopyrightText`, so that the audit fails a ruby whose entry borrows another project's notice, such as jdx/ruby's for rv-ruby's code.
- **One entry for each project the code comes from.** rv-ruby's code reaches each ruby through two patches, one to Ruby's `openssl.rb` and one to OpenSSL, from one commit under one license and notice, so one entry lists both, as one package in the SBOM.

## Code adapted in the recipes

A recipe in `tasks/ruby_builder/` that adapts another project's code marks it as an SPDX snippet too, as this repository's `CONTRIBUTING.md` requires, and the code can reach a ruby through what the recipe makes, as the stub header that the iOS build compiles Ruby against reaches the library compiled with it. An entry lists such a file in its `build_files`, as it lists a patch in its `patches`, and one entry serves a project whose code reaches a ruby both ways, as xord/cruby's reaches the iOS ruby through a patch and a recipe.

- **The audit reads every recipe, and the map says which rubies each is for.** A recipe holds code for the rubies of one or two platforms, and the audit has no other way to learn which recipe built a ruby than the platform list that its entry gives. The snippets of a file that no entry lists fail every ruby, so that a new snippet is mapped when it is written. The snippets of a file whose entries all list other platforms are left to those platforms' rubies. Reading only the files an entry lists would miss each new snippet, a table of recipes by platform in the audit would repeat the platform list of the entry, and the files a process has loaded are not those of the release's second audit, which runs in another process.
- **Only `tasks/ruby_builder/` is read.** It holds the recipes. A test fails when another file of `tasks/` or `lib/` holds a snippet, so that a person decides whether that code reaches a ruby, and lists the file there when it only reads rubies, as `lib/outfit/ruby_contents.rb` does.
- **A snippet needs a string to count.** The code compiles to constants that carry none of its text, so an entry's evidence is a string that code beside it leaves in the same file, such as the message in the function that a patch changes. Like every `platforms` list of a part, the entry's list rests on how each platform builds, and nothing in the audit sees a recipe change for another platform.
- **Moving the code into a patch would put it in Ruby's source.** A stub header that only the build compiles against is part of the build, and Outfit changes as little of Ruby's source as it can.

## What the audit refuses

- A file no component owns, or a compiled file its component doesn't list.
- A library a compiled file needs that neither the system nor the ruby provides.
- LGPL code inside another file, found by its byte signatures (`libxcrypt` linked into libruby, say), or an LGPL library linked into any binary whose source isn't published and whose object code the ruby doesn't carry beside the library's source.
- A component whose license asks for its source, without the source published.
- In a default ruby, a component or gem under a license `licensing.md` rules "opt-in only".
- A gem in the ruby under a forbidden license, one that declares none, or a cached gem holding copyleft text nobody reviewed.
- A CA bundle that isn't the one its entry pins, and a component whose version changed from the pin.
- A snippet of another project's code in a patch its build applied, or in a recipe, that no component the ruby holds lists under the snippet's license, or whose copyright lines that component's notices don't carry.
- On macOS, a Mach-O file that needs a newer macOS than the floor, or declares none.

The audit runs inside every ruby's build, so a ruby that breaks the policy is never archived.

## Traps

- **Add the component first.** A new library in a ruby fails the audit until its entry in `licenses.yml` lists its files, license, and notice. Write the entry before the pin in `sources.yml`.
- **Ruby's `LEGAL` comes from the Ruby source the ruby is built from.** The builder, and the command line for the release's second audit of each ruby, read it from the tarball of Ruby's pin (`RubySource.legal`), and `Notices` writes it under `ruby/` in place of any `LEGAL` in `inputs/notices/ruby/`. A copy kept among the notices drifted from the source it described ([#44](https://github.com/outfit-rb/build-tools/issues/44)), and outfit-rb/builds-dev builds a new commit of Ruby's master each day. So the command line needs that tarball too, from the download cache or from the pin's URL.
- **The notices describe the ruby alone.** They say so, and point at the source bundle of each release that publishes the ruby, with VERSION in its name, since a ruby holds no version of Outfit's; the gems installed into it later, and the programs that carry it, are for others to give notices for.

- **A move of Ruby's pin can fail on `LEGAL`.** When the Ruby source a ruby is built from lists a path the map doesn't, or drops one the map lists, every ruby built from it fails the audit until the map's `legal` matches; a caller that builds Ruby's master each day meets that the day `LEGAL` changes.
- **A caller's map follows its own patches.** The audit reads the series of the patches submodule, which a caller's `patches` input checks out, so the audit fails a caller's rubies whose patches adapt more code than this repository's, or whose map lacks an entry this repository's has, until the caller's map lists that code.
- **A platform list in a part rests on how that platform builds.** A part of `missing/` lists the rubies whose C library lacks the function, such as glibc before 2.38 for `strlcat`; a new floor or C library changes that list, and nothing in the audit sees it, since the files hold no string that proves the code is there.
- **The Big5 tables have an entry of their own as well as a part.** The audit makes a package of `big5-tables`, and adds the license of the part to Ruby's package; `enc/trans/big5` gets the same license from each.

## What the audit doesn't do

- Judge the gems installed into a ruby later.
- Add to or correct Ruby's `LEGAL`, which is Ruby's to keep.
- Give legal advice.
