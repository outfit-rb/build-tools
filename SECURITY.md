# Security policy

## Report a vulnerability privately

Report a vulnerability in Outfit's build code, the code and reusable workflows in this repository that build, check, and audit rubies, through GitHub's private vulnerability reporting, never on GitHub Issues, in an email thread, or anywhere else others can read it:

1. Open [the repository's Security tab](https://github.com/outfit-rb/build-tools/security) and choose **Report a vulnerability**, or go straight to [a new private advisory](https://github.com/outfit-rb/build-tools/security/advisories/new).
2. Fill in the form. Only the project's maintainers can see what you send.

To report a vulnerability in a published ruby, follow [the security policy of outfit-rb/builds](https://github.com/outfit-rb/builds/blob/trunk/SECURITY.md) instead.

If you aren't sure that a problem is a vulnerability, report it privately anyway.

## What to include

- The version of Outfit's build code, from the tag of the release you use.
- Your system: your operating system's version, and the platform of the ruby you build.
- How to reproduce the problem: the commands you ran, and what happened.

## Which versions get fixes

Outfit fixes the newest release of its build code. It makes no promise that an earlier release gets a fix. A fix ships in a new release, so use [the latest release](https://github.com/outfit-rb/build-tools/releases/latest).
