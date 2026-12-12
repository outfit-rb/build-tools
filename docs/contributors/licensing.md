<!-- ONLY HUMANS MAY EDIT THIS FILE! -->

# Licensing of Outfit's rubies

Read this before changing what a ruby holds or writing about its licenses. Read a license in full before saying what it requires. Bring new questions to the maintainer, with quoted sections.

## Two rubies

WHEREAS some developers won't do legal work to ship a ruby, and others will,  
WHEREAS copyleft code can bring what users would miss, such as faster arithmetic on large Integers,  
WHEREAS code compiled or linked into a ruby's binaries can't be added or removed without rebuilding it,  
THEREFORE (Kerrick Long, setdef): every release includes two precompiled rubies for every platform, iOS and Android included:

- the **default ruby**, which a developer gets without choosing, contains third-party content only if shipping the ruby unchanged, with only its `notices`, in any app, through any store, meets every condition of its license: the license asks nothing of the developer beyond the notices, and doesn't forbid terms or technical measures a store adds;
- the **opt-in ruby**, which a developer chooses, may contain third-party content under a license that burdens the developer with additional obligations.

AND "opt-in only" allows a license's code in the opt-in ruby only if it improves the ruby in a noticeable way enough to be worth that license's burden,  
AND code offered under a choice of licenses goes in the default ruby if any license offered is allowed there,  
AND where part of a component is opt-in only, the default ruby holds the rest, if removing that part doesn't need a rebuild or break anything,  
AND both rubies run every program and gem the same; the opt-in ruby may only be faster or more thorough, never the only one where something works,  
AND Outfit's docs tell developers to read the licenses and comply, never how.


## [GCC Runtime Library Exception](https://spdx.org/licenses/GCC-exception-3.1.html)

WHEREAS section 1 allows "terms of your choice",  
WHEREAS its one condition, "Eligible Compilation Processes", governs how the code was compiled, before a developer receives it,  
THEREFORE (Claude Opus 5.5): both.

## [GCC-exception-2.0](https://spdx.org/licenses/GCC-exception-2.0.html) and [GCC-exception-2.0-note](https://spdx.org/licenses/GCC-exception-2.0-note.html)

WHEREAS it gives "unlimited permission to link the compiled version of this file into combinations with other programs, and to distribute those combinations without any restriction coming from the use of this file",  
WHEREAS the license it accompanies still applies only to "modification of the file, and distribution when not linked into a combine executable",  
WHEREAS none of these texts forbids terms or technical measures a store adds,  
WHEREAS GCC-exception-2.0-note "is the same as GCC-exception-2.0 but adds a second paragraph": "people who make modified versions of this file are not obligated to grant this special exception",  
THEREFORE (Claude Opus 5.5): both.

## [MPL-2.0](https://www.mozilla.org/media/MPL/2.0/index.txt)

WHEREAS section 3.1 requires the distributor to "inform recipients",  
WHEREAS Exhibit A places notices "where a recipient would be likely to look",  
WHEREAS an iOS user can't open an app bundle, so only the developer can inform users where they look,  
WHEREAS section 3.1 forbids attempts to "restrict the recipients' rights", which a store's terms may do,  
THEREFORE (Claude Opus 5.5, on balance): opt-in only.

## [CPL-1.0](https://spdx.org/licenses/CPL-1.0.html)

WHEREAS section 1 makes "any person or entity that distributes the Program" a Contributor,  
WHEREAS section 3 allows object code under a distributor's "own license agreement" only if it "states that source code for the Program is available from such Contributor",  
WHEREAS IBM's [CPL FAQ](http://web.archive.org/web/20110104182817/http://www.ibm.com:80/developerworks/library/os-cplfaq.html) says object code compiled "without modification" still needs "a statement that the source code is available from you",  
WHEREAS the FAQ says "content released under the CPL may be distributed under the EPL", whose [1.0](https://www.eclipse.org/legal/epl/epl-v10.html) section 3 has the same words,  
WHEREAS [EPL-2.0](https://spdx.org/licenses/EPL-2.0.html) section 3.1(b) allows another license only if it "effectively disclaims on behalf of all other Contributors all warranties and conditions",  
THEREFORE (Claude Opus 5.5): opt-in only.

## [CDLA-Permissive-2.0](https://github.com/rustls/webpki-roots/blob/main/LICENSE-CCADB)

WHEREAS section 2.1 requires only the "text of this agreement with the shared Data",  
WHEREAS it doesn't forbid terms a store adds,  
THEREFORE (Claude Opus 5.5): both.

## [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0)

WHEREAS section 4(a) requires "a copy of this License", arguably given by one inside an app,  
WHEREAS giving a copy is done by including it, where MPL-2.0's informing must reach the recipient,  
WHEREAS section 4(d) accepts notices "within a NOTICE text file",  
WHEREAS section 4(b) binds whoever changes the files,  
WHEREAS section 9 binds only a developer who offers a warranty,  
WHEREAS section 4 allows "additional or different license terms" for the work as a whole,  
THEREFORE (Claude Opus 5.5, on balance): both,  
AND every file under it that an Outfit patch changes contains a notice saying so.

## [Apache-2.0 WITH LLVM-exception](https://spdx.org/licenses/LLVM-exception.html)

WHEREAS the exception lifts sections 4(a), 4(b), and 4(d) for portions "embedded into an Object form",  
THEREFORE (Claude Opus 5.5): both.

## [OFL-1.1](https://spdx.org/licenses/OFL-1.1.html)

WHEREAS condition 2 allows bundling "with any software", if each copy "contains the above copyright notice and this license",  
WHEREAS the [SIL FAQ](https://openfontlicense.org/ofl-faq/) 1.4 allows "mobile device applications",  
WHEREAS the SIL FAQ 1.17 neither "encourages" nor "prohibits" copy protection,  
WHEREAS the SIL FAQ 1.20 calls an About-box mention "good practice",  
WHEREAS the SIL FAQ 1.24 says a channel's terms "cannot replace or restrict the terms of the OFL",  
THEREFORE (Claude Opus 5.5): both.

## [CC-BY-2.5](https://spdx.org/licenses/CC-BY-2.5.html)

WHEREAS section 4(b) puts credit "where any other comparable authorship credit appears", which only the developer can do,  
WHEREAS App Store encryption, checked on 2026-12-10, left an iPhone app's images plain, so section 4(a)'s ban on "technological measures" didn't decide this,  
THEREFORE (Claude Opus 5.5): opt-in only.

## [LGPL-2.1](https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html) and [LGPL-3.0](https://www.gnu.org/licenses/lgpl-3.0.html)

WHEREAS LGPL-2.1 section 6 requires terms that "permit … reverse engineering" and the library's notice wherever the app "displays copyright notices",  
WHEREAS LGPL-3.0 section 4 requires a "prominent notice", terms that "do not restrict modification … and reverse engineering", and a library the user can replace,  
THEREFORE (Claude Opus 5.5): opt-in only.

## [Ruby's license](https://github.com/ruby/ruby/blob/30054fe83a/COPYING)

WHEREAS its first paragraph offers instead "the terms of the 2-clause BSDL",  
THEREFORE (Claude Opus 5.5): both, as BSD-2-Clause.

## [BSD-2-Clause](https://spdx.org/licenses/BSD-2-Clause.html) and [BSD-3-Clause](https://spdx.org/licenses/BSD-3-Clause.html)

WHEREAS condition 2 puts the notice "in the documentation and/or other materials provided with the distribution",  
WHEREAS BSD-3-Clause adds only a ban on using names "to endorse or promote products",  
WHEREAS [Berkeley's 1999 notice](http://web.archive.org/web/20201120014440/ftp://ftp.cs.berkeley.edu/pub/4bsd/README.Impt.License.Change) deleted the clause on "advertising materials" only from the University of California's "BSD Unix files containing it",  
WHEREAS every BSD-licensed file in a ruby lacks that clause, whoever holds it,  
WHEREAS none of these texts forbids terms or technical measures a store adds,  
THEREFORE (Claude Opus 5.5): both.

## [MIT](https://spdx.org/licenses/MIT.html), [ISC](https://spdx.org/licenses/ISC.html), and Lucent's dtoa license

WHEREAS MIT requires its notice "in all copies or substantial portions of the Software",  
WHEREAS ISC requires its notice to "appear in all copies",  
WHEREAS [Lucent's](https://spdx.org/licenses/dtoa.html) requires its notice "in all copies of any software which is or includes a copy",  
WHEREAS none of these texts forbids terms or technical measures a store adds,  
THEREFORE (Claude Opus 5.5): both.

## [Zlib](https://spdx.org/licenses/Zlib.html)

WHEREAS restriction 1 says an acknowledgment "is not required",  
WHEREAS restriction 2 binds whoever alters "source versions",  
WHEREAS restriction 3 binds only "any source distribution",  
WHEREAS none of these texts forbids terms or technical measures a store adds,  
THEREFORE (Claude Opus 5.5): both.

## [bzip2-1.0.6](https://spdx.org/licenses/bzip2-1.0.6.html)

WHEREAS condition 1 binds only "Redistributions of source code",  
WHEREAS condition 2 says an acknowledgment "is not required", and its ban on claiming "you wrote the original software" is kept by not claiming it,  
WHEREAS condition 3 binds whoever alters "source versions",  
WHEREAS condition 4's ban on using the author's name "to endorse or promote products" is kept by not using it,  
WHEREAS none of these texts forbids terms or technical measures a store adds,  
THEREFORE (Claude Opus 5.5): both.

## [BSL-1.0](https://spdx.org/licenses/BSL-1.0.html)

WHEREAS its notice duty spares copies "solely in the form of machine-executable object code",  
WHEREAS none of these texts forbids terms or technical measures a store adds,  
THEREFORE (Claude Opus 5.5): both.

## [CC0-1.0](https://spdx.org/licenses/CC0-1.0.html) and [MIT-0](https://spdx.org/licenses/MIT-0.html)

WHEREAS CC0-1.0 section 2 waives its rights "for any purpose whatsoever",  
WHEREAS MIT-0 omits MIT's one condition,  
WHEREAS none of these texts forbids terms or technical measures a store adds,  
THEREFORE (Claude Opus 5.5): both.

## Statements that put code in the public domain

WHEREAS Outfit is a product of setdef, a U.S. entity,  
WHEREAS [GNU's license list](https://www.gnu.org/licenses/license-list.html#NoLicense) says some countries let authors "put code in the public domain" by "explicit action which can vary among jurisdictions",  
WHEREAS [the same page](https://www.gnu.org/licenses/license-list.html#PublicDomain) says being in the public domain "is not a license" and means "no license is needed",  
WHEREAS without a license there is no condition to meet and no ban on terms or technical measures a store adds,  
THEREFORE (Claude Opus 5.5, on balance): both.

## Grants without conditions in Ruby's LEGAL

WHEREAS the JIS X 0213 tables' grant, whole, reads "You can use, modify, distribute this table freely.",  
WHEREAS langinfo.c's grant, whole, reads "Permission to use, copy, modify, and distribute this software for any purpose and without fee is hereby granted.",  
WHEREAS neither grant has a "provided that" or any other condition,  
WHEREAS none of these texts forbids terms or technical measures a store adds,  
THEREFORE (Claude Opus 5.5): both.

## pty.c's terms

WHEREAS they read, whole: "This software may be redistributed freely for this purpose, in full or in part, provided that this entire copyright notice is included on any copies of this software and applications and derivations thereof.",  
WHEREAS their one condition, the notice in every copy, is met by Ruby's LEGAL in each ruby's `notices`,  
WHEREAS "this purpose" limits what the grant covers, and isn't a condition a developer has to meet,  
WHEREAS pty.c refers to no purpose before it, while [pty's original README](https://github.com/ruby/ruby/blob/v1_8_7/ext/pty/README) says the module exists "to execute an arbitrary command through pseudo tty",  
WHEREAS a ruby redistributes pty.c only as that module, so its use falls inside the grant on either reading,  
WHEREAS none of these texts forbids terms or technical measures a store adds,  
THEREFORE (Claude Opus 5.5, on balance): both.

## [Unicode-3.0](https://spdx.org/licenses/Unicode-3.0.html)

WHEREAS Unicode's [Terms of Use](https://www.unicode.org/copyright.html) put its data files under "Unicode License v3",  
WHEREAS the license requires its notice to "appear with all copies" or in documentation,  
WHEREAS none of these texts forbids terms or technical measures a store adds,  
THEREFORE (Claude Opus 5.5): both.

## [ICU](https://spdx.org/licenses/ICU.html)

WHEREAS its one condition puts the notice "in all copies of the Software" and "in supporting documentation",  
WHEREAS its ban on a holder's name "in advertising or otherwise to promote the sale, use or other dealings in this Software" is kept by not using that name,  
WHEREAS none of these texts forbids terms or technical measures a store adds,  
THEREFORE (Claude Opus 5.5): both.

## [Unicode's mapping-file grant](http://web.archive.org/web/20040618175143id_/http://www.unicode.org/Public/MAPPINGS/OBSOLETE/EASTASIA/GB/GB2312.TXT)

WHEREAS its one condition, that "this notice remains attached", is met by the notice in a ruby's `notices`,  
WHEREAS none of these texts forbids terms or technical measures a store adds,  
THEREFORE (Claude Opus 5.5): both.

## [PSF-2.0](https://spdx.org/licenses/PSF-2.0.html)

WHEREAS section 2 requires PSF's notice to be "retained in Python alone or in any derivative version",  
WHEREAS section 3's "brief summary of the changes made to Python" binds whoever prepares the derivative work,  
WHEREAS section 8 binds anyone "copying, installing or otherwise using Python" to the agreement,  
WHEREAS the agreement's other sections only disclaim warranty and liability (4 and 5), end it on "material breach" (6), and withhold "PSF trademarks" (7),  
WHEREAS none of these texts forbids terms or technical measures a store adds,  
THEREFORE (Claude Opus 5.5, on balance): both.

## [GPL-3.0-or-later WITH Bison-exception-2.2](https://spdx.org/licenses/Bison-exception-2.2.html)

WHEREAS the exception allows distribution "under terms of your choice",  
WHEREAS a ruby isn't "a parser generator using the skeleton",  
WHEREAS [GPL-3.0](https://spdx.org/licenses/GPL-3.0-or-later.html) section 7 lets such a part "be used separately under those permissions",  
THEREFORE (Claude Opus 5.5): both.

## [GPL-1.0-or-later](https://spdx.org/licenses/GPL-1.0-or-later.html)

WHEREAS paragraph 2(b) reaches "the whole of any work that you distribute or publish",  
THEREFORE (Claude Opus 5.5): opt-in only.

## [Artistic-1.0-Perl](https://spdx.org/licenses/Artistic-1.0-Perl.html)

WHEREAS "the Package" is "the collection of files distributed by the Copyright Holder, and derivatives of that collection of files created through textual modification",  
WHEREAS section 4(b) accepts object code that comes with "the machine-readable source of the Package with your modifications",  
WHEREAS section 5 forbids charging "a fee for this Package itself",  
WHEREAS section 5 allows it in "a larger (possibly commercial) software distribution provided that you do not advertise this Package as a product of your own",  
WHEREAS that ban, like section 9's on using the holder's name "to endorse or promote products", is kept by not advertising, which shipping the ruby unchanged doesn't do,  
WHEREAS section 3's "prominent notice in each changed file" binds whoever changes a file,  
WHEREAS it forbids neither terms nor technical measures a store adds,  
THEREFORE (Claude Opus 5.5, on balance): both,  
AND each ruby holds the source of its code under it in `notices/sources/`,  
AND Outfit's patches must not change any file under it.

## [GPL-2.0-or-later](https://spdx.org/licenses/GPL-2.0-or-later.html)

WHEREAS section 2(b) requires a work that contains it to be licensed "as a whole",  
WHEREAS section 3 requires source or "a written offer, valid for at least three years",  
THEREFORE (Claude Opus 5.5): opt-in only.

## [MinGW-w64 runtime license](https://github.com/mingw-w64/mingw-w64/blob/v14.0.0/COPYING.MinGW-w64-runtime/COPYING.MinGW-w64-runtime.txt)

WHEREAS its parts put notices "in the documentation and/or other materials provided with the distribution", or in all copies,  
WHEREAS clause 5 binds whoever modifies files,  
WHEREAS it puts only "Headers and IDLs imported from Wine" under the LGPL,  
WHEREAS its Cephes part has no grant, only a "FIXME",  
WHEREAS Cephes's published terms say it "may be used freely but it comes with no support or guarantee",  
WHEREAS its author wrote, in the [debian-legal thread](https://lists.debian.org/debian-legal/2004/12/msg00295.html) the notice cites, that a distributor needs "only a permission that allows you to distribute it under your particular terms", and offered "an example boilerplate that worked for BSD",  
WHEREAS the notice reads that as "a-like BSD", and says "it should be fine",  
WHEREAS Debian ships Cephes in [SciPy](https://sources.debian.org/src/scipy/latest/debian/copyright/) as "Copyright: 1984, 1987, 1989, 2000 Stephen L. Moshier" under "License: BSD-3-clause",  
THEREFORE (Claude Opus 5.5, on balance): both.

## Apple's agreements

WHEREAS [Apple's standard app license](https://www.apple.com/legal/internet-services/itunes/dev/stdeula/), section (a), yields to "open-sourced components" on copying and modifying, not on redistributing,  
WHEREAS the [developer agreement](https://developer.apple.com/support/terms/apple-developer-program-license-agreement/), section 3.3.4(A)(v), requires compliance with "all applicable FOSS licensing terms",  
WHEREAS its Attachment 14, section 2.3(C), lifts the App Store's schedules outside the App Store,  
WHEREAS Xcode installs an app built from source on its builder's device,  
THEREFORE (Kerrick Long, setdef): iOS gets both rubies, and each route's compliance is the developer's to work out.
