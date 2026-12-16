#!/bin/sh

# Installs, in an Alpine 3.24 container, the packages each musl Linux job
# needs, pinned by version as the Ubuntu jobs pin theirs:
#
#   alpine-packages.sh build    what builds a musl ruby: a C toolchain,
#                               Rust for YJIT, Perl for OpenSSL's build,
#                               m4 for GMP's (RubyBuilder::Gmp), where
#                               the pins have it,
#                               binutils, whose objdump the license
#                               audit reads compiled files with,
#                               patchelf, which gives each extension
#                               the RUNPATH that finds libruby; and
#                               git, which applies Outfit's patches to
#                               Ruby's source (RubyBuilder::Patches)
#   alpine-packages.sh spec     what checks a musl ruby with ruby/spec:
#                               the build's packages, whose compiler
#                               builds the C API specs' extensions, and
#                               tzdata, the IANA time zone database,
#                               which musl reads a TZ such as
#                               America/New_York from, and which the
#                               image doesn't hold
#
# Each package's version is pinned in inputs/sources.yml, under
# alpine-packages, beside this script's checkout, where the pin move can
# rewrite it, and installed as NAME~UPSTREAM: the pinned version with
# its build number (-rN) taken off, which apk takes as a prefix and so
# matches any build of that upstream version. An Alpine branch keeps
# only each package's newest build, so a rebuild of the pinned version
# installs and a new upstream version fails the job until the pin watch
# moves it.
#
# m4 is the one package that may go unpinned. GMP's configure runs it, and
# a caller whose license map lists no GMP for its musl rubies pins none,
# so the build installs it only where the pins have it. Any other package
# without a pin fails the job.

set -eu

optional=" m4 "
case "${1:?usage: alpine-packages.sh build|spec}" in
  build) names="build-base gcc musl-dev make m4 linux-headers rust cargo perl binutils file tar xz zstd patchelf git" ;;
  spec) names="build-base gcc musl-dev make linux-headers rust cargo perl binutils file tar xz zstd patchelf git tzdata" ;;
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
    case "$optional" in *" $name "*) continue ;; esac
    echo "alpine-packages.sh: $sources pins no version of $name under alpine-packages" >&2
    exit 2
  fi
  set -- "$@" "$name~${version%-r[0-9]*}"
done
apk add --no-cache "$@"
