#!/bin/sh

# Makes Ruby's source from the commit of Ruby's master that a record names
# (tasks/ruby_commit.rb), as Ruby makes its snapshots, into one gzip
# tarball shaped as a release's, FOLDER/ruby-source.tar.gz:
#
#   ruby-source.sh make RECORD FOLDER
#
# It runs two containers of the image the record pins by digest, with
# docker or podman, and that image's Ruby, git, autoconf, and gzip make
# the tarball. The first, with the network, checks the commit out and
# downloads its bundled gems, and checks each against the record before
# anything reads it (RubyCommit#prepare). The second runs Ruby's
# tool/make-snapshot with no network at all, so that it reads nothing the
# record doesn't pin, where it would otherwise download each gem from
# RubyGems.org unchecked. One record makes the same bytes each time.

set -eu

[ $# -eq 3 ] && [ "$1" = make ] || { echo "usage: ruby-source.sh make RECORD FOLDER" >&2; exit 2; }
records=$(cd "$(dirname "$2")" && pwd)
record=$(basename "$2")
folder=$3
tools=$(cd "$(dirname "$0")/../.." && pwd)

fail() {
  echo "ruby-source.sh: $*" >&2
  exit 1
}

engine=$(command -v docker || command -v podman) || fail "neither docker nor podman is on PATH"
# Each container runs as this account, so that this account owns what it
# writes: docker's root is the computer's, rootless podman's this account.
user=0:0
[ "$(basename "$engine")" != docker ] || user="$(id -u):$(id -g)"

image=$(sed -n "s/^image: *['\"]\{0,1\}\([^'\"]*\)['\"]\{0,1\} *\$/\1/p" "$records/$record")
[ -n "$image" ] || fail "$2 names no image"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

echo "Pulling $image" >&2
"$engine" pull --quiet "$image" >/dev/null

"$engine" run --rm --user "$user" -e HOME=/tmp -v "$tools:/tools:ro" -v "$records:/records:ro" -v "$work:/work" "$image" \
  ruby -r /tools/tasks/ruby_commit -e 'exit RubyCommit.main(ARGV)' -- prepare "/records/$record" /work

"$engine" run --rm --network none --user "$user" -e HOME=/tmp -v "$work:/work" -w /work "$image" \
  ruby ruby/tool/make-snapshot -srcdir=/work/ruby -archname=ruby-source -packages=gzip /work/made

mkdir -p "$folder"
mv "$work/made/ruby-source.tar.gz" "$folder/"
