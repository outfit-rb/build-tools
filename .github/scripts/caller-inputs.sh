#!/bin/sh

# Puts in place of this repository's own what the repository that calls
# a reusable workflow declares, before anything reads it:
#
#   caller-inputs.sh CALLER PINS PATCHES
#
# CALLER is the calling repository's checkout, and PINS a folder in it
# laid out as inputs/ is here, whose sources.yml, licenses.yml, and
# notices/ take the place of inputs/'s, so that every task and step
# reads the caller's from the paths it always reads. The three come as
# one declaration, since the license map lists each pin's version, and
# notices/ contains the license text of each component the map lists.
# PATCHES is the path of the caller's submodule of outfit-rb/patches:
# the script fetches that submodule's commit from outfit-rb/patches and
# checks this repository's patches submodule out at it, so that every
# build applies the caller's series. An empty PINS or
# PATCHES keeps this repository's own. Run it from the root of this
# repository's checkout.

set -eu

[ $# -eq 3 ] || { echo "usage: caller-inputs.sh CALLER PINS PATCHES" >&2; exit 2; }
caller=$1
pins=$2
patches=${3%/}

fail() {
  echo "caller-inputs.sh: $*" >&2
  exit 1
}

# Each path the caller declares has to lead inside its checkout.
inside() {
  case "$1" in
    /* | *\\*) fail "$1 is not a path inside the calling repository" ;;
  esac
  case "/$1/" in
    */../*) fail "$1 is not a path inside the calling repository" ;;
  esac
}

if [ -n "$pins" ]; then
  inside "$pins"
  from="$caller/$pins"
  [ -f "$from/sources.yml" ] || fail "the calling repository's $pins has no sources.yml"
  [ -f "$from/licenses.yml" ] || fail "the calling repository's $pins has no licenses.yml"
  [ -d "$from/notices" ] || fail "the calling repository's $pins has no notices folder"
  rm -rf inputs/notices
  cp "$from/sources.yml" inputs/sources.yml
  cp "$from/licenses.yml" inputs/licenses.yml
  cp -R "$from/notices" inputs/notices
  echo "Building from the pins, license map, and notices of the calling repository's $pins"
fi

if [ -n "$patches" ]; then
  inside "$patches"
  entry=$(git -C "$caller" ls-tree HEAD -- "$patches")
  read -r _ kind commit _ <<EOF
$entry
EOF
  [ "$kind" = commit ] || fail "the calling repository's $patches is not a submodule"
  # git gives up on a fetch that stalls for a minute; the step's
  # timeout-minutes bounds the whole of it.
  echo "Fetching outfit-rb/patches at $commit, the calling repository's $patches, into patches" >&2
  git -C patches -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=60 fetch --quiet --depth 1 origin "$commit"
  git -C patches checkout --quiet --detach "$commit"
fi
