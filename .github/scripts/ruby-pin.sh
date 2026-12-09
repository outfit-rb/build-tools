#!/bin/sh

# Prints the Ruby a job's ruby/setup-ruby installs: mise.toml's pin, the
# Ruby every other job and every contributor runs, since fledge build
# takes the runtime of the Ruby that runs it.
#
#   ruby-pin.sh
#
# On Windows, RubyInstaller publishes no build of Ruby's master or of a
# preview, so for a pin such as ruby-dev or 4.1.0-preview1 it prints
# head: RubyInstaller's rolling build of Ruby's master, as setup-ruby
# installs it that day. No runtime is built from such a build, and the parity check
# compares an app with the runtime's own Ruby, never with this one. head
# is not pinned, and goes when the pin is a release RubyInstaller builds.

set -eu

pin=$(sed -n 's/^ruby = { version = "\([^"]*\)".*/\1/p' mise.toml)
[ -n "$pin" ] || { echo "ruby-pin.sh: mise.toml pins no Ruby" >&2; exit 1; }

case "${RUNNER_OS:-}:$pin" in
  Windows:*-*) echo head ;;
  *) echo "$pin" ;;
esac
