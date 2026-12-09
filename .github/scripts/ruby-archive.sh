#!/usr/bin/env bash

# Builds Fledge's own Ruby for glibc Linux, tasks/ruby_archive.rb's
# archive, in Ubuntu 22.04, whose glibc 2.35 is the archive's floor.
# Every input is pinned: the image by digest, in runtime/sources.yml
# (images.ubuntu-jammy, which the pin watch moves); the file of each
# package apt installs, by its path in Ubuntu's archive and its SHA-256,
# there too (ubuntu-jammy-packages); and, here, the Ruby that runs the
# task by SHA-256.
#
#   .github/scripts/ruby-archive.sh PLATFORM
#
# runs the build in the image with docker, or with the program set in
# FLEDGE_CONTAINER (podman, say), on a computer of PLATFORM's
# architecture (x86_64-linux or aarch64-linux), and leaves the archive
# in tmp/ruby-archive/ruby-VERSION-PLATFORM.tar.gz, with its build logs
# in tmp/ruby-archive/PLATFORM/logs. The downloads the task makes are
# kept in the folder Fledge's builds keep them in
# ($XDG_CACHE_HOME/fledge/downloads), each checked by its SHA-256, and
# so are the package files, which .github/scripts/deb-packages.rb
# downloads there before the image starts, since the image has no curl
# and no CA certificates to download them itself.
#
#   .github/scripts/ruby-archive.sh --in-image PLATFORM FILE...
#
# is what runs in the image: it checks each package FILE, below the
# download cache, by the SHA-256 that names its folder, has apt install
# them with no package index, so that apt takes nothing but those files,
# downloads the Ruby that runs the task and checks it, runs the task,
# and prints the archive's SHA-256. It is for this image only.

set -euo pipefail

# The Ruby that runs the task: ruby/setup-ruby's own build of Ruby for
# Ubuntu 22.04, from
# ruby/ruby-builder, at the folder it was built for. jdx/ruby's, which
# need glibc 2.17, would serve too.
DRIVER_VERSION=4.1.0-preview1
DRIVER_URL=https://github.com/ruby/ruby-builder/releases/download/ruby-$DRIVER_VERSION/ruby-$DRIVER_VERSION-ubuntu-22.04

usage() {
  echo "usage: ruby-archive.sh [--in-image] x86_64-linux|aarch64-linux [FILE...]" >&2
  exit 2
}

# Sets machine, the architecture uname names, and driver_arch and
# driver_sha256, ruby-builder's name for it and its build's SHA-256.
architecture() {
  case $1 in
    x86_64-linux)
      machine=x86_64 driver_arch=x64
      driver_sha256=4c53513de4cd9fdb52bd97629abe117ea2bfb4ca6653d369debb8ff6063b86c4
      ;;
    aarch64-linux)
      machine=aarch64 driver_arch=arm64
      driver_sha256=e2afab1bb67915f502b3e70918839e27a8622c5508a3df9dcf5f462955129043
      ;;
    *) usage ;;
  esac
}

# Prints the image the build runs in, which runtime/sources.yml pins
# (the index of every architecture's image, from Docker Hub), named with
# its registry so that podman needs no list of them.
image() {
  local pinned
  pinned=$("$1/.github/scripts/pinned-images.sh" env "$1/runtime/sources.yml" | sed -n 's/^UBUNTU_JAMMY=//p')
  [ -n "$pinned" ] || { echo "ruby-archive.sh: runtime/sources.yml pins no images.ubuntu-jammy" >&2; exit 1; }
  case $pinned in
    */*) echo "$pinned" ;;
    *) echo "docker.io/library/$pinned" ;;
  esac
}

# Fledge builds each platform on a computer of that platform, so a
# machine of another architecture is refused rather than emulated.
same_machine() {
  local here
  here=$(uname -m)
  [ "$here" = arm64 ] && here=aarch64
  if [ "$here" != "$machine" ]; then
    echo "ruby-archive.sh: $platform is built on $machine, and this computer is $here" >&2
    exit 1
  fi
}

in_image() {
  same_machine
  local cache=/cache/fledge/downloads file files=()
  [ "$#" -gt 0 ] || usage
  for file in "$@"; do
    echo "${file%%/*}  $cache/$file" | sha256sum --strict --quiet -c -
    files+=("$cache/$file")
  done
  export DEBIAN_FRONTEND=noninteractive
  # The image holds no package index, and nothing here fetches one, so
  # apt can take nothing but these files. With --no-download, apt 2.4
  # fails on them ("Pathname to install is not absolute").
  apt-get install -y -qq --no-install-recommends "${files[@]}"

  local toolcache=/opt/hostedtoolcache/Ruby/$DRIVER_VERSION
  curl -fsSL --retry 3 -o /tmp/driver.tar.gz "$DRIVER_URL-$driver_arch.tar.gz"
  echo "$driver_sha256  /tmp/driver.tar.gz" | sha256sum --strict -c -
  mkdir -p "$toolcache"
  tar -xzf /tmp/driver.tar.gz -C "$toolcache" --no-same-owner
  rm /tmp/driver.tar.gz
  export PATH="$toolcache/$driver_arch/bin:$PATH"
  ruby -v

  local status=0
  ruby tasks/ruby_archive.rb "$platform" || status=$?
  # The checkout is the caller's: hand back what the build wrote there.
  if [ -n "${FLEDGE_OWNER:-}" ] && [ -d tmp/ruby-archive ]; then
    chown -R "$FLEDGE_OWNER" tmp/ruby-archive
  fi
  [ "$status" -eq 0 ] || exit "$status"
  sha256sum tmp/ruby-archive/ruby-*-"$platform".tar.gz
}

on_host() {
  same_machine
  local root cache container image owner=() listed package packages=()
  root=$(cd "$(dirname "$0")/../.." && pwd)
  image=$(image "$root")
  cache=${XDG_CACHE_HOME:-$HOME/.cache}/fledge/downloads
  container=${FLEDGE_CONTAINER:-docker}
  mkdir -p "$cache"
  listed=$(ruby "$root/.github/scripts/deb-packages.rb" ubuntu-jammy-packages "$platform")
  # A loop, not mapfile, which macOS's bash 3.2 lacks.
  while IFS= read -r package; do
    [ -z "$package" ] || packages+=("$package")
  done <<<"$listed"
  # Docker's root is the computer's root, so the build hands back what it
  # wrote. Rootless podman's root is the account that runs it, so what the
  # build wrote is the account's, and a chown to the account's ID,
  # which is another user's inside its user namespace, would take it away.
  [ "$(basename "$container")" = podman ] || owner=(-e "FLEDGE_OWNER=$(id -u):$(id -g)")
  # The archive's notices name the commit that built it, which git in the
  # image may not read from a checkout another user owns.
  "$container" run --rm -v "$root:/fledge" -v "$cache:/cache/fledge/downloads" -w /fledge \
    -e XDG_CACHE_HOME=/cache -e "FLEDGE_COMMIT=$(git -C "$root" rev-parse HEAD)" ${owner[@]+"${owner[@]}"} "$image" \
    .github/scripts/ruby-archive.sh --in-image "$platform" ${packages[@]+"${packages[@]}"}
}

if [ "${1:-}" = --in-image ]; then
  platform=${2:-}
  architecture "$platform"
  shift 2
  in_image "$@"
else
  platform=${1:-}
  architecture "$platform"
  on_host
fi
