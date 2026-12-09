#!/bin/sh

# Prints the Ruby a job's ruby/setup-ruby installs: mise.toml's pin, the
# Ruby every other job and every contributor runs, since fledge build
# takes the runtime of the Ruby that runs it.
#
#   ruby-pin.sh
#
# mise's ruby-dev, Ruby's master, is setup-ruby's head on every system:
# on Linux and macOS ruby/ruby-dev-builder's build of the day, on Windows
# RubyInstaller's rolling one. On Windows, RubyInstaller publishes no
# build of a preview either, so for a pin such as 4.1.0-preview1 it
# prints head there too. No runtime is built from such a build, and the
# parity check compares an app with the runtime's own Ruby, never with
# this one. head is not pinned, as ruby-dev is not, and goes when the pin
# is a release.

set -eu

pin=$(sed -n 's/^ruby = { version = "\([^"]*\)".*/\1/p' mise.toml)
[ -n "$pin" ] || { echo "ruby-pin.sh: mise.toml pins no Ruby" >&2; exit 1; }

case "${RUNNER_OS:-}:$pin" in
  *:ruby-dev | Windows:*-*) echo head ;;
  *) echo "$pin" ;;
esac
