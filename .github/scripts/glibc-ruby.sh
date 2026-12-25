#!/usr/bin/env bash

# Builds a glibc Linux ruby (ruby tasks/ruby_builder.rb) in the image
# whose glibc is the ruby's floor (Outfit::Platform#glibc_minimum), so
# that what the builder compiles there (bin/ruby, libruby, libxcrypt,
# and Ruby itself, where the platform's Ruby pin names no archive)
# needs no newer glibc than that, and every program holds that glibc's
# start code: manylinux_2_28, whose glibc is 2.28, for x86_64-linux's
# rubies and aarch64-linux's opt-in ruby, and manylinux_2_39, whose glibc
# is 2.39, for aarch64-linux's default ruby, since glibc's aarch64 start
# code carries glibc's linking exception only from glibc 2.37.
#
#   .github/scripts/glibc-ruby.sh PLATFORM [optin]
#
# runs the build in the image, on a computer of PLATFORM's architecture
# (x86_64-linux or aarch64-linux), and leaves the ruby where rake
# ruby leaves it, in tmp/ruby/: PLATFORM's default ruby, or with
# optin its opt-in ruby, which builds a Ruby of its own
# (RubyBuilder::BuiltRuby). It runs the image with docker, as
# CI's runners have it (podman's docker command serves too). On a
# computer without docker, and with no root to install it, it unpacks
# the image with crane (go-containerregistry's, which mise.toml pins on
# Linux) and enters it with bubblewrap, which needs no root where the
# kernel lets users make user namespaces, as root of a namespace of its
# own, with the checkout, the downloads, and the built Rubies bound in
# as docker binds them. It first downloads the
# Ruby that runs the build in the image, which has no Ruby of its own
# (inputs/sources.yml's manylinux-ruby), and the AlmaLinux Perl
# packages into the folder the builds keep downloads in
# ($XDG_CACHE_HOME/outfit/downloads), each checked by its SHA-256, with
# the computer's own Ruby.
#
#   .github/scripts/glibc-ruby.sh --in-image PLATFORM KIND ARCHIVE PACKAGE...
#
# is what runs in the image: it checks ARCHIVE, that Ruby as the image
# sees it, and each PACKAGE, the image's AlmaLinux Perl packages in
# inputs/sources.yml's order, by their SHA-256 again, installs the
# packages together, and runs the builder with that Ruby, for the ruby
# KIND names, default or optin. It is for these images only.
#
# The images are PyPA's, pinned by digest in inputs/sources.yml:
# manylinux_2_28 (manylinux, and glibc's image for aarch64-linux's
# opt-in ruby) is AlmaLinux 8 with a newer GCC from its gcc-toolset, and
# manylinux_2_39 (manylinux) AlmaLinux 10 with its own GCC; each has
# binutils, make, Perl, xz, and patchelf, which is everything the builder
# runs but some Perl modules AlmaLinux ships apart: on AlmaLinux 8,
# IPC::Cmd and Time::Piece, which OpenSSL's Configure loads (and open,
# which libxcrypt's configure loads, in the pins of a caller whose
# license map lists libxcrypt), and on AlmaLinux 10 those
# OpenSSL's Configure and make load; those packages and the ones they
# need that the image lacks are pinned beside the images (almalinux-perl
# and almalinux-10-perl). manylinux2014, whose
# glibc is 2.17, would lower the floor further, but its base, CentOS 7,
# reached end of life on 2024-06-30 (pypa/manylinux's README), and the
# floor stays as low as a maintained image gives
# (Outfit::Platform::GLIBC_MINIMUM). The build of aarch64-linux's opt-in
# ruby carries the source of its image's glibc (inputs/sources.yml,
# glibc), so that image moves only with that source.
# Move the pins on purpose, and rebuild both platforms.

set -euo pipefail

usage() {
  echo "usage: glibc-ruby.sh x86_64-linux|aarch64-linux [optin]" >&2
  echo "       glibc-ruby.sh --in-image x86_64-linux|aarch64-linux default|optin ARCHIVE PACKAGE..." >&2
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

# Sets build, the words after tasks/ruby_builder.rb that build the
# ruby KIND names: the platform's default ruby, or its opt-in
# ruby; and perls, the key in inputs/sources.yml of the AlmaLinux Perl
# packages the image of that ruby needs (#image).
runtime_kind() {
  case $1 in
    default) build=("$platform") ;;
    optin) build=("$platform" optin) ;;
    *) usage ;;
  esac
  case "$platform $1" in
    "aarch64-linux default") perls=almalinux-10-perl ;;
    *) perls=almalinux-perl ;;
  esac
}

# Prints the image the ruby is built in, by its digest: aarch64-linux's
# opt-in ruby's is the one whose glibc's source that ruby carries
# (glibc), and every other the platform's (manylinux).
image() {
  case "$platform $kind" in
    "aarch64-linux optin") pin glibc image ;;
    *) pin manylinux images "$platform" ;;
  esac
}

# Prints the value at the keys given in inputs/sources.yml.
pin() {
  ruby -ryaml -e 'puts YAML.safe_load_file("inputs/sources.yml").dig(*ARGV)' "$@"
}

# Prints the keys of the pin of each of the image's AlmaLinux Perl
# packages for the platform (perls), a package a line.
perl_packages() {
  ruby -ryaml -e '
    perls, platform = ARGV
    YAML.safe_load_file("inputs/sources.yml").fetch(perls).each do |name, pin|
      puts [perls, name, *(pin.key?("platforms") ? ["platforms", platform] : [])].join(" ")
    end' "$perls" "$platform"
}

# Outfit builds each platform on a computer of that platform, so a
# machine of another architecture is refused rather than emulated.
same_machine() {
  local here
  here=$(uname -m)
  [ "$here" = arm64 ] && here=aarch64
  if [ "$here" != "$machine" ]; then
    echo "glibc-ruby.sh: $platform is built on $machine, and this computer is $here" >&2
    exit 1
  fi
}

in_image() {
  same_machine
  local archive=$1 sha256 driver=/tmp/driver keys index=0
  shift
  local packages=("$@")
  sha256=$(sed -n '/^manylinux-ruby:$/,/^[a-z]/p' inputs/sources.yml |
    sed -n "/^    $platform:\$/,/sha256:/{/sha256:/{s/^ *sha256: *//p;q;};}")
  echo "$sha256  $archive" | sha256sum --strict -c -
  mkdir -p "$driver"
  tar -xzf "$archive" -C "$driver" --no-same-owner
  PATH="$(dirname "$(find "$driver" -maxdepth 3 -path '*/bin/ruby' -print -quit)"):$PATH"
  export PATH CC=gcc
  ruby -v
  while read -ra keys; do
    echo "$(pin "${keys[@]}" sha256)  ${packages[index]:?one PACKAGE for each AlmaLinux Perl package of the image}" | sha256sum --strict -c -
    index=$((index + 1))
  done < <(perl_packages)
  [ "$index" = "${#packages[@]}" ] || usage
  rpm --install --nosignature "${packages[@]}"
  # sed, not head, reads each to its end, so that no program dies of
  # SIGPIPE under pipefail.
  gcc --version | sed -n 1p
  ldd --version | sed -n 1p

  local status=0
  ruby tasks/ruby_builder.rb "${build[@]}" || status=$?
  # The checkout, the downloads, and the built Rubies are the caller's:
  # hand back what the build wrote there, tmp, which the build may have
  # made, included, since the runner's next step writes beside tmp/ruby.
  .github/scripts/hand-back.sh /outfit "$XDG_CACHE_HOME/outfit"
  exit "$status"
}

on_host() {
  same_machine
  local root cache rubies archive keys file packages=()
  root=$(cd "$(dirname "$0")/../.." && pwd)
  cd "$root"
  cache=${XDG_CACHE_HOME:-$HOME/.cache}/outfit/downloads
  # The Rubies builds compiled, each named for the digest of its inputs
  # (RubyBuilder::BuiltRuby), beside the downloads.
  rubies=${XDG_CACHE_HOME:-$HOME/.cache}/outfit/rubies
  mkdir -p "$cache" "$rubies"
  archive=$(ruby .github/scripts/fetch_pin.rb manylinux-ruby platforms "$platform")
  while read -ra keys; do
    packages+=("$(ruby .github/scripts/fetch_pin.rb "${keys[@]}")")
  done < <(perl_packages)
  for file in "$archive" "${packages[@]}"; do
    case $file in
      "$cache"/*) ;;
      *) echo "glibc-ruby.sh: $file is not in $cache" >&2; exit 1 ;;
    esac
  done
  local image
  image=$(image)
  set -- .github/scripts/glibc-ruby.sh --in-image "$platform" "$kind" "/cache/outfit/downloads/${archive#"$cache"/}" \
    "${packages[@]/#"$cache"//cache/outfit/downloads}"
  # The ruby's notices hold the commit it is built at: OUTFIT_COMMIT, of
  # OUTFIT_REPOSITORY, as rubies.yml gives a caller's, or else this
  # checkout's, which git in the image may not read from a checkout
  # another user owns.
  OUTFIT_COMMIT=${OUTFIT_COMMIT:-$(git rev-parse HEAD)}
  export OUTFIT_COMMIT
  if command -v docker >/dev/null; then
    exec docker run --rm -v "$root:/outfit" -v "$cache:/cache/outfit/downloads" -v "$rubies:/cache/outfit/rubies" \
      -w /outfit -e XDG_CACHE_HOME=/cache -e SOURCE_DATE_EPOCH -e OUTFIT_COMMIT -e OUTFIT_REPOSITORY \
      -e OUTFIT_OWNER="$(id -u):$(id -g)" "$image" "$@"
  fi
  unprivileged "$image" "$root" "$cache" "$rubies" "$@"
}

# unprivileged IMAGE ROOT CACHE RUBIES COMMAND...: runs COMMAND in IMAGE as
# docker run would, with no daemon and no root, and returns its status.
# crane export writes the image's filesystem, its layers applied in
# order, as one tar; the image's environment is its config's Env. Files
# it writes are already the caller's, so no OUTFIT_OWNER.
unprivileged() {
  local image=$1 root=$2 cache=$3 rubies=$4 rootfs status=0 variable
  shift 4
  for variable in crane bwrap; do
    command -v "$variable" >/dev/null || {
      echo "glibc-ruby.sh: no docker, and no $variable to run $image without them" >&2
      exit 1
    }
  done
  rootfs=$(mktemp -d "${TMPDIR:-/tmp}/manylinux.XXXXXX")
  crane export "$image" - | tar -x -C "$rootfs" --no-same-owner --delay-directory-restore --exclude='dev/*'
  local environment=()
  while IFS= read -r variable; do
    environment+=(--setenv "${variable%%=*}" "${variable#*=}")
  done < <(crane config "$image" | ruby -rjson -e 'puts JSON.parse(STDIN.read).dig("config", "Env")')
  for variable in SOURCE_DATE_EPOCH OUTFIT_COMMIT OUTFIT_REPOSITORY; do
    [ -z "${!variable:-}" ] || environment+=(--setenv "$variable" "${!variable}")
  done
  bwrap --unshare-user --uid 0 --gid 0 --unshare-pid --unshare-ipc --unshare-uts --die-with-parent \
    --bind "$rootfs" / --proc /proc --dev /dev --tmpfs /tmp --ro-bind /etc/resolv.conf /etc/resolv.conf \
    --bind "$root" /outfit --bind "$cache" /cache/outfit/downloads --bind "$rubies" /cache/outfit/rubies --chdir /outfit \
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
  [ "$kind" = optin ] || [ "$#" -le 1 ] || usage
  architecture "$platform"
  runtime_kind "$kind"
  on_host
fi
