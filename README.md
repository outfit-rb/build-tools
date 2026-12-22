# Outfit's build tools

The code that builds, checks, and audits Outfit's rubies, and the [reusable workflows](.github/workflows) that [outfit-rb/builds](https://github.com/outfit-rb/builds) and [outfit-rb/builds-dev](https://github.com/outfit-rb/builds-dev) call to build them. A ruby is [Ruby](https://www.ruby-lang.org/) in a folder that runs from anywhere. This repository is for people who change how a ruby is built, or who call these workflows.

To download a ruby or use one, start at [Outfit's documentation](https://github.com/outfit-rb/.github/blob/trunk/docs/README.md).

## Documentation

- [Rubies](https://github.com/outfit-rb/.github/blob/trunk/docs/reference/rubies.md): what is in a ruby on each platform.
- [Releases](https://github.com/outfit-rb/.github/blob/trunk/docs/reference/releases.md): platforms, file names, versions, and URLs.
- [Licenses in a ruby](https://github.com/outfit-rb/.github/blob/trunk/docs/explanation/licenses-in-a-ruby.md): whose work a ruby is, and why each platform has two.
- [Contributor documentation](docs/contributors/README.md): how the build works, and the rulings on each license.
- [Changelog](CHANGELOG.md): what changes for callers of the workflows.
- [Get help](https://github.com/outfit-rb/.github/blob/trunk/docs/README.md#get-help) with a question or a problem.

Report a vulnerability privately, as the [security policy](SECURITY.md) says. To change the code, read [CONTRIBUTING.md](CONTRIBUTING.md).

## License

Outfit's code here is under [AGPL-3.0-or-later](LICENSES/AGPL-3.0-or-later.txt) and its documentation under [CC-BY-SA-4.0](LICENSES/CC-BY-SA-4.0.txt). Files that go into a ruby have other licenses: [`REUSE.toml`](REUSE.toml) gives the license of every file.

## How this was made

I use three words for how code and prose comes to exist. Code or prose I wrote, I typed by hand, with nothing generated. Code or prose I wrought, an AI agent generated while I iterated with it, and I reviewed every change before committing it, so I take responsibility for every diff. Code or prose I requested, an agent built with little or no review from me, in the style of a "dark factory."

The code, tests, and workflows here, and this README, were requested. Agents built them from my goals and decisions, with little review of the diffs. In place of review, the project's rules require every change to pass `bin/check` before its push, and 100% line and branch coverage of each file on every system CI tests. [declare-ai.org](https://declare-ai.org/1.0.0/total.html).
