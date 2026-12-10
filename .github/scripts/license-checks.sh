#!/bin/sh
# The license audit's own checks on one platform's runtimes, as ci.yml's
# x86_64 Linux leg runs them for each runtime its run built: that the
# release assets beside the archive in RUNTIMES are the very notices the
# runtime carries, and its notices/sources/ the release's source bundle
# byte for byte, but its README; that a second audit of the unpacked
# archive agrees with the build's; that the audit still fails when a
# GPL library and a GPL gem are slipped in (.github/scripts/plant_gpl.rb);
# and that the SPDX project's own tool accepts the SBOM. It checks the
# platform's default runtime, and its copyleft runtime (ADR 108) too when
# RUNTIMES holds one, as a glibc Linux platform's artifact does
# (RuntimeBuilder.released).
# It unpacks each runtime into RUNNER_TEMP/audit-PLATFORM, or
# RUNNER_TEMP/audit-PLATFORM-copyleft, and reads compiled files with the
# LLVM tools OUTFIT_LLVM names.
#
#   license-checks.sh PLATFORM RUNTIMES
set -eu
platform=${1:?usage: license-checks.sh PLATFORM RUNTIMES}
runtimes=${2:?usage: license-checks.sh PLATFORM RUNTIMES}

# check NAME: the checks of the ruby whose assets are named
# ruby-VERSION.NAME, NAME being the platform's word (tasks/release_name.rb),
# or with _copyleft after it, its copyleft ruby's.
check() {
  name=$1
  work="$RUNNER_TEMP/audit-$name"
  rm -rf "$work" "$work-bundle"
  mkdir -p "$work"
  tar -xzf "$runtimes"/ruby-*."$name".tar.gz -C "$work"
  tree=$(echo "$work"/ruby-*)
  cmp "$tree/notices/sbom.spdx.json" "$runtimes"/ruby-*."$name".spdx.json
  cmp "$tree/notices/NOTICES.txt" "$runtimes"/ruby-*."$name".notices.txt
  case "$platform" in
    *-linux | *-linux-musl | *-mingw-ucrt)
      mkdir -p "$work-bundle"
      tar -xzf "$runtimes"/ruby-*."$name".lgpl-sources.tar.gz -C "$work-bundle"
      bundle=$(echo "$work-bundle"/ruby-*-lgpl-sources)
      rm "$bundle/README.txt"
      diff -r "$bundle" "$tree/notices/sources"
      ;;
    *)
      if ls "$runtimes"/ruby-*."$name".lgpl-sources.tar.gz 2>/dev/null; then echo "::error::$platform ships no LGPL library"; exit 1; fi
      if [ -e "$tree/notices/sources" ]; then echo "::error::$platform's runtime holds notices/sources/, but ships nothing that asks for its source"; exit 1; fi
      ;;
  esac
  ruby tasks/license_audit.rb --platform "$platform" --tree "$tree"
  # The tampering goes into a copy, so that the SBOM check reads the
  # runtime as it was built.
  cp -R "$tree" "$work/tampered"
  extension=$(ruby .github/scripts/plant_gpl.rb "$platform" "$work/tampered")
  if ruby tasks/license_audit.rb --platform "$platform" --tree "$work/tampered" > "$work/tampered.txt"; then
    cat "$work/tampered.txt"
    echo "::error::the audit passed $name's runtime with a GPL library and a GPL gem in it"
    exit 1
  fi
  grep -F "VIOLATION: unlisted-binary: $extension:" "$work/tampered.txt"
  grep -F "gem-copyleft-1.0.0 is GPL-3.0-only, which the policy does not allow" "$work/tampered.txt"
  pipx run --spec spdx-tools==0.8.3 pyspdxtools -i "$tree/notices/sbom.spdx.json"
}

word=$(ruby -r ./tasks/release_name -e 'print ReleaseName.platform(ARGV[0])' "$platform")
check "$word"
for archive in "$runtimes"/ruby-*."$word"_copyleft.tar.gz; do
  if [ -e "$archive" ]; then check "${word}_copyleft"; fi
done
