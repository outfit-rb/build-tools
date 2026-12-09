#!/usr/bin/env bash

# Builds a glibc Linux runtime (ruby tasks/runtime_builder.rb) in
# manylinux_2_28, whose glibc 2.28 is the runtime's floor, so that
# what the builder compiles there (the launcher, bin/ruby, libxcrypt,
# and Ruby itself, where the platform's Ruby pin names no archive)
# needs no newer glibc than that.
#
#   .github/scripts/glibc-runtime.sh PLATFORM [copyleft]
#
# runs the build in the image, on a computer of PLATFORM's architecture
# (x86_64-linux or aarch64-linux), and leaves the runtime where rake
# runtime leaves it, in tmp/runtime/: PLATFORM's default runtime, or with
# copyleft its copyleft runtime (ADR 108), which unpacks the Ruby the
# default runtime's build kept (RuntimeBuilder::BuiltRuby). It runs the image with docker, as
# CI's runners have it (podman's docker command serves too). On a
# computer without docker, and with no root to install it, it unpacks
# the image with crane (go-containerregistry's, which mise.toml pins on
# Linux) and enters it with bubblewrap, which needs no root where the
# kernel lets users make user namespaces, as root of a namespace of its
# own, with the checkout, the downloads, and the built Rubies bound in
# as docker binds them. It first downloads the
# Ruby that runs the build in the image, which has no Ruby of its own
# (runtime/sources.yml's manylinux-ruby), and the AlmaLinux Perl
# packages into the folder Fledge's builds keep downloads in
# ($XDG_CACHE_HOME/fledge/downloads), each checked by its SHA-256, with
# the computer's own Ruby. Before the image, it builds AppImage's
# runtime, which links musl, in Alpine (appimage_runtime, below), the
# same way.
#
#   .github/scripts/glibc-runtime.sh --in-image PLATFORM KIND ARCHIVE PACKAGE...
#
# is what runs in the image: it checks ARCHIVE, that Ruby as the image
# sees it, and each PACKAGE, runtime/sources.yml's almalinux-perl in its
# order, by their SHA-256 again, installs the packages together, and
# runs the builder with that Ruby, for the runtime KIND names, default
# or copyleft. It is for this image only.
#
# The image is PyPA's, pinned by digest in runtime/sources.yml
# (manylinux): manylinux_2_28 is AlmaLinux 8 with a newer GCC from its
# gcc-toolset, binutils, make, Perl, xz, and patchelf, which is
# everything the builder runs but two Perl modules AlmaLinux ships
# apart: open (perl-open), which libxcrypt's configure loads, and
# IPC::Cmd and Time::Piece, which OpenSSL's Configure loads; those
# packages and the ones they need that the image lacks are pinned beside
# the image (almalinux-perl). manylinux2014, whose
# glibc is 2.17, would lower the floor further, but its GCC 10 analyzer
# reports a double free in the launcher that is not there, and the
# launcher's analysis stays a gate (runtimes.md, "The glibc floor").
# Move the pins on purpose, and rebuild both platforms.

set -euo pipefail

usage() {
  echo "usage: glibc-runtime.sh x86_64-linux|aarch64-linux [copyleft]" >&2
  echo "       glibc-runtime.sh --in-image x86_64-linux|aarch64-linux default|copyleft ARCHIVE PACKAGE..." >&2
  exit 2
}

# Sets machine, the architecture uname names.
architecture() {
  case $1 in
    x86_64-linux) machine=x86_64 ;;
    aarch64-linux) machine=aarch64 ;;
    *) usage ;;
  esac
}

# Sets runtime, the words after tasks/runtime_builder.rb that build the
# runtime KIND names: the platform's default runtime, or its copyleft
# runtime.
runtime_kind() {
  case $1 in
    default) runtime=("$platform") ;;
    copyleft) runtime=("$platform" copyleft) ;;
    *) usage ;;
  esac
}

# Prints the value at the keys given in runtime/sources.yml.
pin() {
  ruby -ryaml -e 'puts YAML.safe_load_file("runtime/sources.yml").dig(*ARGV)' "$@"
}

# Prints the keys of the pin of each of runtime/sources.yml's
# almalinux-perl packages for the platform, a package a line.
perl_packages() {
  ruby -ryaml -e '
    YAML.safe_load_file("runtime/sources.yml").fetch("almalinux-perl").each do |name, pin|
      puts ["almalinux-perl", name, *(pin.key?("platforms") ? ["platforms", ARGV[0]] : [])].join(" ")
    end' "$platform"
}

# Fledge builds each platform on a computer of that platform, so a
# machine of another architecture is refused rather than emulated.
same_machine() {
  local here
  here=$(uname -m)
  [ "$here" = arm64 ] && here=aarch64
  if [ "$here" != "$machine" ]; then
    echo "glibc-runtime.sh: $platform is built on $machine, and this computer is $here" >&2
    exit 1
  fi
}

in_image() {
  same_machine
  local archive=$1 sha256 driver=/tmp/driver keys index=0
  shift
  local packages=("$@")
  sha256=$(sed -n '/^manylinux-ruby:$/,/^[a-z]/p' runtime/sources.yml |
    sed -n "/^    $platform:\$/,/sha256:/{/sha256:/{s/^ *sha256: *//p;q;};}")
  echo "$sha256  $archive" | sha256sum --strict -c -
  mkdir -p "$driver"
  tar -xzf "$archive" -C "$driver" --no-same-owner
  PATH="$(dirname "$(find "$driver" -maxdepth 3 -path '*/bin/ruby' -print -quit)"):$PATH"
  export PATH CC=gcc
  ruby -v
  while read -ra keys; do
    echo "$(pin "${keys[@]}" sha256)  ${packages[index]:?one PACKAGE for each almalinux-perl package}" | sha256sum --strict -c -
    index=$((index + 1))
  done < <(perl_packages)
  [ "$index" = "${#packages[@]}" ] || usage
  rpm --install --nosignature "${packages[@]}"
  # sed, not head, reads each to its end, so that no program dies of
  # SIGPIPE under pipefail.
  gcc --version | sed -n 1p
  ldd --version | sed -n 1p

  local status=0
  ruby tasks/runtime_builder.rb "${runtime[@]}" || status=$?
  # The checkout, the downloads, and the built Rubies are the caller's:
  # hand back what the build wrote there, tmp, which the build may have
  # made, included, since the runner's next step writes beside tmp/runtime.
  .github/scripts/hand-back.sh /fledge "$XDG_CACHE_HOME/fledge"
  exit "$status"
}

on_host() {
  same_machine
  local root cache rubies archive keys file packages=()
  root=$(cd "$(dirname "$0")/../.." && pwd)
  cd "$root"
  cache=${XDG_CACHE_HOME:-$HOME/.cache}/fledge/downloads
  # The Rubies builds compiled, each named for the digest of its inputs
  # (RuntimeBuilder::BuiltRuby), beside the downloads.
  rubies=${XDG_CACHE_HOME:-$HOME/.cache}/fledge/rubies
  mkdir -p "$cache" "$rubies"
  archive=$(ruby .github/scripts/fetch_pin.rb manylinux-ruby platforms "$platform")
  while read -ra keys; do
    packages+=("$(ruby .github/scripts/fetch_pin.rb "${keys[@]}")")
  done < <(perl_packages)
  for file in "$archive" "${packages[@]}"; do
    case $file in
      "$cache"/*) ;;
      *) echo "glibc-runtime.sh: $file is not in $cache" >&2; exit 1 ;;
    esac
  done
  local image
  image=$(pin manylinux images "$platform")
  appimage_runtime "$root" "$cache" "$rubies"
  set -- .github/scripts/glibc-runtime.sh --in-image "$platform" "$kind" "/cache/fledge/downloads/${archive#"$cache"/}" \
    "${packages[@]/#"$cache"//cache/fledge/downloads}"
  # The runtime's notices name the commit that built it, which git in the
  # image may not read from a checkout another user owns.
  FLEDGE_COMMIT=$(git rev-parse HEAD)
  export FLEDGE_COMMIT
  if command -v docker >/dev/null; then
    exec docker run --rm -v "$root:/fledge" -v "$cache:/cache/fledge/downloads" -v "$rubies:/cache/fledge/rubies" \
      -w /fledge -e XDG_CACHE_HOME=/cache -e SOURCE_DATE_EPOCH -e FLEDGE_COMMIT -e FLEDGE_APPIMAGE_RUNTIME \
      -e FLEDGE_OWNER="$(id -u):$(id -g)" "$image" "$@"
  fi
  unprivileged "$image" "$root" "$cache" "$rubies" "$@"
}

# appimage_runtime ROOT CACHE RUBIES: AppImage's runtime links musl
# statically, and this image has no musl, so it is built first in the
# Alpine image the musl runtimes build in (runtime/sources.yml's
# images.alpine-ruby), into the checkout, and FLEDGE_APPIMAGE_RUNTIME
# names it for the build in this image, which puts it in tools/. The
# file is removed first, so that a failed build leaves none an earlier
# commit made.
appimage_runtime() {
  local root=$1 cache=$2 rubies=$3 image built=tmp/appimage-runtime/runtime-$machine
  image=$(pin images alpine-ruby image)
  rm -f "$root/$built"
  set -- sh -c "trap '.github/scripts/hand-back.sh /fledge /cache/fledge' EXIT
    .github/scripts/alpine-packages.sh appimage && ruby tasks/runtime_builder.rb appimage-runtime $built"
  if command -v docker >/dev/null; then
    docker run --rm -v "$root:/fledge" -v "$cache:/cache/fledge/downloads" -w /fledge -e XDG_CACHE_HOME=/cache \
      -e FLEDGE_OWNER="$(id -u):$(id -g)" "$image" "$@"
  else
    unprivileged "$image" "$root" "$cache" "$rubies" "$@"
  fi
  FLEDGE_APPIMAGE_RUNTIME=/fledge/$built
  export FLEDGE_APPIMAGE_RUNTIME
}

# unprivileged IMAGE ROOT CACHE RUBIES COMMAND...: runs COMMAND in IMAGE as
# docker run would, with no daemon and no root, and returns its status.
# crane export writes the image's filesystem, its layers applied in
# order, as one tar; the image's environment is its config's Env. Files
# it writes are already the caller's, so no FLEDGE_OWNER.
unprivileged() {
  local image=$1 root=$2 cache=$3 rubies=$4 rootfs status=0 variable
  shift 4
  for variable in crane bwrap; do
    command -v "$variable" >/dev/null || {
      echo "glibc-runtime.sh: no docker, and no $variable to run $image without them" >&2
      exit 1
    }
  done
  rootfs=$(mktemp -d "${TMPDIR:-/tmp}/manylinux.XXXXXX")
  crane export "$image" - | tar -x -C "$rootfs" --no-same-owner --delay-directory-restore --exclude='dev/*'
  local environment=()
  while IFS= read -r variable; do
    environment+=(--setenv "${variable%%=*}" "${variable#*=}")
  done < <(crane config "$image" | ruby -rjson -e 'puts JSON.parse(STDIN.read).dig("config", "Env")')
  for variable in SOURCE_DATE_EPOCH FLEDGE_COMMIT FLEDGE_APPIMAGE_RUNTIME; do
    [ -z "${!variable:-}" ] || environment+=(--setenv "$variable" "${!variable}")
  done
  bwrap --unshare-user --uid 0 --gid 0 --unshare-pid --unshare-ipc --unshare-uts --die-with-parent \
    --bind "$rootfs" / --proc /proc --dev /dev --tmpfs /tmp --ro-bind /etc/resolv.conf /etc/resolv.conf \
    --bind "$root" /fledge --bind "$cache" /cache/fledge/downloads --bind "$rubies" /cache/fledge/rubies --chdir /fledge \
    --clearenv "${environment[@]}" --setenv HOME /root --setenv XDG_CACHE_HOME /cache "$@" || status=$?
  # The image keeps some folders read-only, which rm cannot empty.
  chmod -R u+w "$rootfs"
  rm -rf "$rootfs"
  return "$status"
}

if [ "${1:-}" = --in-image ]; then
  platform=${2:-}
  architecture "$platform"
  runtime_kind "${3:-}"
  [ -n "${5:-}" ] || usage
  shift 3
  in_image "$@"
else
  [ "$#" -le 2 ] || usage
  platform=${1:-}
  kind=${2:-default}
  [ "$kind" = copyleft ] || [ "$#" -le 1 ] || usage
  architecture "$platform"
  runtime_kind "$kind"
  on_host
fi
