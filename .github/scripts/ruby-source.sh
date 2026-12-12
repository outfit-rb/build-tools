#!/bin/sh

# Writes the record of the newest commit of Ruby's master
# (tasks/ruby_commit.rb), with its entry in a changelog, or makes Ruby's
# source from the commit a record names, as Ruby makes its snapshots, into
# one gzip tarball shaped as a release's, FOLDER/ruby-source.tar.gz:
#
#   ruby-source.sh record RECORD [CHANGELOG]
#   ruby-source.sh make RECORD FOLDER
#
# Each runs in containers, with docker or podman. record runs in the image
# below, and writes it into the record; RECORD and CHANGELOG are paths
# under the folder it runs in. make runs two containers of the image the
# record names, whose Ruby, git, autoconf, and gzip make the tarball. The
# first, with the network, checks the commit out and downloads its bundled
# gems, and checks each against the record before anything reads it
# (RubyCommit#prepare). The second runs Ruby's tool/make-snapshot with no
# network at all, so that it reads nothing the record doesn't pin, where it
# would otherwise download each gem from RubyGems.org unchecked. One record
# makes the same bytes each time.

set -eu

# The image a record is made with: Docker Hub's Ruby on Debian 13, by the
# digest of the tag's multi-platform index, whose git, autoconf, and gzip
# Ruby's master makes its source with. A record holds the image it was made
# with, so a move of this pin changes no record already made.
IMAGE=docker.io/library/ruby:4.1.0-preview1-trixie@sha256:febc9e5b583f3b9140978ed23c5a40537d4407db27a8fd22bb6f7d952f0927e7

usage() {
  echo "usage: ruby-source.sh record RECORD [CHANGELOG] | make RECORD FOLDER" >&2
  exit 2
}

fail() {
  echo "ruby-source.sh: $*" >&2
  exit 1
}

case "${1:-}:$#" in
  record:2 | record:3 | make:3) ;;
  *) usage ;;
esac
tools=$(cd "$(dirname "$0")/../.." && pwd)

engine=$(command -v docker || command -v podman) || fail "neither docker nor podman is on PATH"
# Each container runs as this account, so that this account owns what it
# writes: docker's root is the computer's, rootless podman's this account.
user=0:0
[ "$(basename "$engine")" != docker ] || user="$(id -u):$(id -g)"

pull() {
  echo "Pulling $1" >&2
  "$engine" pull --quiet "$1" >/dev/null
}

if [ "$1" = record ]; then
  shift
  pull "$IMAGE"
  exec "$engine" run --rm --user "$user" -e HOME=/tmp -v "$tools:/tools:ro" -v "$PWD:/caller" -w /caller "$IMAGE" \
    ruby -r /tools/tasks/ruby_commit -e 'exit RubyCommit.main(ARGV)' -- record "$IMAGE" "$@"
fi

records=$(cd "$(dirname "$2")" && pwd)
record=$(basename "$2")
folder=$3
image=$(sed -n "s/^image: *['\"]\{0,1\}\([^'\"]*\)['\"]\{0,1\} *\$/\1/p" "$records/$record")
[ -n "$image" ] || fail "$2 names no image"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
pull "$image"

"$engine" run --rm --user "$user" -e HOME=/tmp -v "$tools:/tools:ro" -v "$records:/records:ro" -v "$work:/work" "$image" \
  ruby -r /tools/tasks/ruby_commit -e 'exit RubyCommit.main(ARGV)' -- prepare "/records/$record" /work

"$engine" run --rm --network none --user "$user" -e HOME=/tmp -v "$work:/work" -w /work "$image" \
  ruby ruby/tool/make-snapshot -srcdir=/work/ruby -archname=ruby-source -packages=gzip /work/made

mkdir -p "$folder"
mv "$work/made/ruby-source.tar.gz" "$folder/"
