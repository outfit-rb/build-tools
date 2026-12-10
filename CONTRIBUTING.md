<!-- ONLY HUMANS MAY EDIT THIS FILE! -->

# Working on Outfit's builds

These are the working rules for everyone who changes this repository: people, and the AI agents they run. They are the project's shared rules, so they apply to every contributor, humans and AI agents alike.

## The Tao of Outfit

Someone who gives a Ruby program to a person without a ruby has to give them a ruby too. Outfit builds rubies for computers and phones of every kind, keeps each one as current as the latest work of Ruby's maintainers, and lets anyone take them into their own software without owing anyone that software's source. Where a ruby doesn't build or run on a platform, Outfit changes as little of Ruby's source as it can, in a way that anyone building a ruby there could use, and drops each change once a new release of Ruby makes it unnecessary.

## What the project is

This repository holds the scripts and GitHub Actions workflows that build rubies from Ruby's published source and Outfit's patches, and publish them for anyone to download. They run on GitHub's infrastructure with no person in the path, and when they can't finish, they file a GitHub issue.

## Committing to the trunk

The project practices trunk-based development.

- **Run the tests** with `bin/check` before every push.
- **Check code or tests that behave differently on Windows, on Windows.** This covers anything that reads `File::ALT_SEPARATOR` or `Gem.win_platform?`, and anything that depends on paths, line endings, `fork`, or signals.
- **Check a change to `.github/workflows/*.yml`** by loading the file with `YAML.safe_load_file` and running each changed `run:` string exactly as YAML parsed it.
- **When the push is refused because `trunk` moved,** read the diff, rebase, run the gate again if risky, and push again. Read the diff every time, even when the incoming commit messages look unrelated: two changes can rebase cleanly and still break each other.
- **After you push, wait for nothing.** Don't watch a CI/Proof run or poll for its result. Check work before the push, not after it.
- **Keep every push releasable.** When a goal takes several commits, hide the unfinished code behind a feature flag or build it by branch by abstraction, and land it in slices.
- **Every agent pushes the commits it wrote immediately.** Nobody collects other agents' commits to land them, nobody sets a landing order or asks others to stop pushing, and nobody keeps working with gate-passing unpushed commits.
- **Fix or quarantine a flaky test right away,** recording the reason, instead of rerunning it until it passes. Never delete or disable a test to make the build faster.
- **Review on origin.** Review never blocks a push that passes the gate, because follow-up commits and reverts handle feedback.

## Spikes

A spike, prototype, or probe is throwaway code. It never reaches `trunk`, and nobody pushes it anywhere else either, except a probe that needs CI's runners, which may go on a throwaway branch if needed. When it's done and you've [written things down](#writing-things-down) delete the spike. Write production code afresh after the decision, and never grow it from a spike.

## Commit messages

Write every commit message in the [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/) format: `<type>(<scope>): <description>`, or `<type>: <description>` with no scope.

- The type is one of `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`, `build`, `ci`, `chore`, or `revert`, in lowercase.
- The scope is optional. It is the part of the code the change affects, in lowercase.
- The description is a short summary in the imperative mood ("add", not "added" or "adds"), with no period at the end.
- A body, after a blank line, explains why this implementation was chosen over others. It never re-states the diff or explains anything obvious from reading the patch.
- A breaking change has a `BREAKING CHANGE: <description>` footer.
- An agent commit has a `Co-authored-by: <model-and-version>` footer.

For example: `feat(linux): build aarch64-linux-musl rubies`

## Writing code

- **Get each fact from its source.** Run the tool, read the current documentation or source, or read a run's result. This matters most for facts that depend on a version, such as a gem's API or how Ruby behaves in a given version, because memory about a dependency goes stale, especially for projects that change often. Never pass on an AI agent's or a tool's claim as fact without checking it, and say which facts you checked and which you didn't.
- **Reuse before you build.** The project carries as little code as it can. Before you write a parser, protocol, server, format reader, cryptographic primitive, or anything else of that kind, look for reliable code that already exists: the Ruby standard library first, then gems that are maintained, documented, and tested. Code written for this repository in place of a library needs the same written reason that a new dependency does.
- **Code is a liability.** The more code the project carries, the more can go wrong and the harder it is to maintain.
- **Improve software design** according to the Boy Scout Rule, with refactorings in separate commits before implementation. Make the change easy (warning: this may be hard), then make the easy change.
- **TDD tests every change in behavior.** Confirm that each new test fails without the change: a test that passes either way proves nothing.
- **Update the user documentation** in the same commit as a change to anything users see. Watch your prose style, and use best practices for developer docs.
-- **Write the doc comment** for every public class, module, constant, and method in the matching `.rbs` declaration in `sig/`. A comment directly above a `def`, `class`, or `module` in `lib/` would be RDoc documentation, which doesn't go in `.rb` files. Don't leave commented-out code, history notes, or decorative divider comments in the source.
- **Comment why, not what.** Rename a variable or extract a method instead of explaining unclear code. Write a comment for a reason the code can't show, such as a constraint from outside the project or the choice of an algorithm.

## Writing things down

This is an exclusive list of places where project information may live, even temporarily.

| Axis | As it was | As it is | As it will be |
| - | - | - | - |
| Requirements: what the software does for its stakeholders, externally observable behavior | Git history; `CHANGELOG.md`, for changes over time; closed issues | Tests; user documentation† | Open issues |
| API contract: what a caller can rely on | Git history; `CHANGELOG.md`, for changes over time | Standardized API contract documentation | Open issues |
| Architecture: the few decisions the structure rests on | Superseded ADRs, only in git history | Accepted ADRs | Proposed ADRs |
| Code design: the externally unobservable mechanisms of how parts work and interact, and why | Git history | Design documents | Nowhere |
| Constraining facts: facts that constrain requirements or code design | Git history; closed issues | Code comments; contributor docs (e.g. ADRs, design documents), subject to the bullets below | The open issue whose work they constrain |

- Decide a code design at the last responsible moment with the facts in hand while building it, then record it as it is. Never write a code design ahead of the code, in an issue or anywhere else. (Don't let this stop you from writing detailed requirements as soon as you know them.)
- Change a design document when a code design decision changes, never because behavior did. The two vary independently.
- A design document explains a part to the people who change it: its concepts, how its pieces fit, why it is shaped this way, its traps, and what it deliberately doesn't do.
- Contributor docs must not restate the code, tests, API contract documentation, or code comments. If anybody who knows the language, libraries, and framework who reads the code, tests, and comments is confused or is curious (without the ability to answer their curiosity) or thinks another alternative is better (even when the maintainer knows it's worse), the contributor docs should assuage them. If they are instead bored because they've seen it before, the contributor docs should not include that information. This includes but is not limited to design documents.
- Contributor docs other than ADRs must only hold information that can't live in a single place nearer the code, such as a code comment. Non-exhaustive examples include cross-cutting code design; architecture too small for an ADR; operational workflows; or information about the community.
- Standardized API contract documentation describes the API contract from the caller's side, never how the code does the work inside. RDoc is the standard for public Ruby, a jdx/Usage spec is the standard for a CLI, and so on.
- Check a fact at its source before anything rests on it, on the platform it's about. A decision that rests on an unchecked fact waits, which may be a blocker.
- A recorded fact is not a decision, and must not imply one. Include details like what was spiked or checked, how, on which platform and version, and the result. When implementing the work, put durable facts where they belong.
- Issues may contain proposed or approved requirements or API contracts, and an issue that doesn't specify which can't be assumed to have already been approved or rejected. Formal templates, like those found in Cockburn's _Writing Effective Use Cases_ or Wiegers' _Software Requirements, Third Edition_, are worth considering.
- `CHANGELOG.md` follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/). It lists only what changes for the people who use the project: new commands, flags, and public APIs; behavior they can observe; deprecations; removals; and breaking changes. Write each entry for them, never as a restatement of a diff or a commit message. Tests, documentation, refactorings, examples, tooling, CI, and style changes stay out. New entries go under Unreleased, which covers the time since the last tag, so a commit that undoes an earlier unreleased change removes its entry. Unreleased must be considered as a whole, not an append-only log. Once a release's section is dated, never edit its contents.

† **In a project being built under README-Driven Development,** the user documentation is written ahead of the code, as its requirements. Everywhere else, it describes only what the software does today.

## Security

Every ruby that Outfit publishes ends up inside other people's software.

- Start a subprocess with an array of arguments, never a single string a shell would parse.
- Build file paths from parts with `File.join` or `Pathname`, and check that a path built from outside input stays inside the directory you meant it for.
- Never hardcode a secret, such as an API key. Take a secret from a file or standard input, never from a flag or an environment variable: the system shows every process's arguments to other users in its process listing, and every child process inherits the environment. Never print a secret.
- Before every network request, have the program say on standard error what it is about to do, and give the request a time limit, so that no command waits on the network in silence or forever.
- Check every download against its pinned SHA-256 before anything reads it.
- Never call `Marshal.load` or `YAML.unsafe_load` on data from outside the process.
- Commits, issues, comments, docs, and code contain only what anyone could find in public sources. Never put in them your machine's names, paths, or hardware, or anything said in a private conversation, and never quote a person from one. An ADR lists its deciders by role, with links to the public issues.

## Quality gates

The quality gates are the checks that `bin/check` runs. Every change has to pass all of them, with zero errors and zero warnings. Their thresholds only ever go up. When a change fails a gate, fix the change; never lower a threshold, turn off a check, or exclude code to get it through.

Coverage is 100% for each file, on every system CI tests. A test skipped on one system can drop that system's branch coverage below 100% and turn its job red, even though every test passes. Never skip a test on one system to make it pass. Pass the system-dependent value in, such as a path separator or a platform flag, so the test runs everywhere.

When a gate (a RubyCritic score, a Reek smell, a RuboCop length limit) pushes the design, it's actually pushing you to remember OOA&D & OOP best practices. They properly flag bad code, but their suggestions are naive. Don't game them or comply naively; take responsibility for the object design improving over time.

### What the maintainer decides

Ask the maintainer before you change any of these:

- product scope
- licensing
- significant changes to UX/DX.

## Copyright and licenses

The project follows the [REUSE Specification](https://reuse.software/spec-3.3/). Whatever ends up in the rubies that Outfit publishes is MIT-0 for code and CC0-1.0 for documentation, so that anyone who takes a ruby owes nothing for it. Everything else is AGPL-3.0-or-later for code and CC-BY-SA-4.0 for documentation. `REUSE.toml` declares the copyright and license of the project's files, so they have no SPDX headers. Examples in documentation use snippet comments, MIT-0.

A file under a copyleft or share-alike license must not be copied from elsewhere without permission from the maintainer. A file copied from elsewhere, with that permission or under a permissive or public-domain license, has its license in its SPDX header, and the license's text goes in `LICENSES/`. Run `reuse lint` before you push when copying or porting code.

Code ported from another project (an algorithm translated into Ruby, a table, a regex, etc.), as opposed to code only inspired by it, goes between `# SPDX-SnippetBegin` and `# SPDX-SnippetEnd` comments in its file. Inside them, give the upstream license as `SPDX-License-Identifier`, the upstream copyright as `SPDX-SnippetCopyrightText`, and an `SPDX-SnippetComment` that gives the upstream project's name and file and says what the port changed. `reuse lint` must still pass.
