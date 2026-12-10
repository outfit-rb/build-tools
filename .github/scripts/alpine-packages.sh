#!/bin/sh

# Installs, in an Alpine 3.24 container, the packages each musl Linux job
# needs, pinned by version as the Ubuntu jobs pin theirs:
#
#   alpine-packages.sh build    what builds a musl ruby: a C toolchain,
#                               Rust for YJIT, Perl for OpenSSL's build,
#                               binutils, whose objdump the license
#                               audit reads compiled files with, and
#                               patchelf, which gives each extension
#                               the RUNPATH that finds libruby
#
# Each package's version is pinned in inputs/sources.yml, under
# alpine-packages, beside this script's checkout, where the pin move can
# rewrite it, and installed as NAME~UPSTREAM: the pinned version with
# its build number (-rN) taken off, which apk takes as a prefix and so
# matches any build of that upstream version. An Alpine branch keeps
# only each package's newest build, so a rebuild of the pinned version
# installs and a new upstream version fails the job until the pin watch
# moves it.
# The versions are read with awk, since installed.yml's delivery Alpine has no Ruby.

set -eu

case "${1:?usage: alpine-packages.sh build}" in
  build) names="build-base gcc musl-dev make linux-headers rust cargo perl binutils file tar xz zstd patchelf" ;;
  *)
    echo "alpine-packages.sh: unknown role $1" >&2
    exit 2
    ;;
esac
sources="$(dirname "$0")/../../inputs/sources.yml"
set --
for name in $names; do
  version=$(awk -v name="$name:" '
    /^[^ #]/ { inside = ($0 == "alpine-packages:") }
    inside && $1 == name { print $2; exit }' "$sources")
  if [ -z "$version" ]; then
    echo "alpine-packages.sh: $sources pins no version of $name under alpine-packages" >&2
    exit 2
  fi
  set -- "$@" "$name~${version%-r[0-9]*}"
done
apk add --no-cache "$@"
