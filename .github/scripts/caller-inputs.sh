#!/bin/sh

# Puts in place of this repository's own what the repository that calls
# a reusable workflow declares, before anything reads it:
#
#   caller-inputs.sh CALLER PINS
#
# CALLER is the calling repository's checkout, and PINS a folder in it
# laid out as inputs/ is here, whose sources.yml, licenses.yml, and
# notices/ take the place of inputs/'s, so that every task and step
# reads the caller's from the paths it always reads. The three come as
# one declaration, since the license map lists each pin's version, and
# notices/ contains the license text of each component the map lists.
# An empty PINS keeps this repository's own. Run it from the root of
# this repository's checkout.

set -eu

[ $# -eq 2 ] || { echo "usage: caller-inputs.sh CALLER PINS" >&2; exit 2; }
caller=$1
pins=$2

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
