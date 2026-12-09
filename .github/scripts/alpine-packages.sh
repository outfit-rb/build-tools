#!/bin/sh

# Installs, in an Alpine 3.24 container, the packages each musl Linux job
# needs, pinned by version as the Ubuntu jobs pin theirs:
#
#   alpine-packages.sh build    what builds a musl runtime: a C toolchain,
#                               Rust for YJIT, Perl for OpenSSL's build,
#                               binutils, whose objdump the license
#                               audit reads compiled files with, and
#                               what appimage installs
#   alpine-packages.sh appimage what builds AppImage's runtime
#                               (RuntimeBuilder::AppImageRuntime), which
#                               .github/scripts/glibc-runtime.sh builds
#                               here for a glibc runtime: a C toolchain,
#                               meson and samurai for libfuse, and the
#                               static zstd and mimalloc it links
#   alpine-packages.sh apps     what a developer on Alpine builds apps
#                               with: git for Bundler, binutils' objdump,
#                               squashfs-tools' mksquashfs for an
#                               AppImage, and a C toolchain with
#                               pkg-config, which compile a gem with no
#                               build for the Ruby, as my_cool_app's
#                               ledger has none for 4.1, and linux-headers, the
#                               kernel's headers, which build-base leaves
#                               out and the libffi ffi 1.17.4 carries
#                               includes
#   alpine-packages.sh deliver  what installed.yml's delivery checks a built app with, on
#                               a computer with no Ruby: script(1) and
#                               pgrep for the console,
#                               desktop-file-validate; file, which
#                               reads an icon's size; and curl, which
#                               asks a server app as a browser would
#   alpine-packages.sh parity   what the parity check needs beyond apps:
#                               GLib's gio, which launches a windowed
#                               app's desktop entry as a desktop does
#
# Each package's version is pinned in runtime/sources.yml, under
# alpine-packages, beside this script's checkout, where the pin move can
# rewrite it, and installed as NAME~UPSTREAM: the pinned version with
# its build number (-rN) taken off, which apk takes as a prefix and so
# matches any build of that upstream version. An Alpine branch keeps
# only each package's newest build, so a rebuild of the pinned version
# installs and a new upstream version fails the job until the pin watch
# moves it.
# The versions are read with awk, since installed.yml's delivery Alpine has no Ruby.

set -eu

case "${1:?usage: alpine-packages.sh build|appimage|apps|deliver|parity}" in
  build) names="build-base gcc musl-dev make linux-headers rust cargo perl binutils file tar xz zstd meson samurai zstd-dev zstd-static mimalloc2-dev" ;;
  appimage) names="build-base gcc musl-dev make linux-headers binutils tar xz meson samurai zstd-dev zstd-static mimalloc2-dev" ;;
  apps) names="git binutils tar squashfs-tools build-base gcc musl-dev make linux-headers pkgconf" ;;
  deliver) names="util-linux-misc procps-ng desktop-file-utils file curl" ;;
  parity) names="glib" ;;
  *)
    echo "alpine-packages.sh: unknown role $1" >&2
    exit 2
    ;;
esac
sources="$(dirname "$0")/../../runtime/sources.yml"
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
