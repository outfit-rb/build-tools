#!/bin/sh

# Hands back to the runner's account what a container wrote in the folders
# it mounted from the runner:
#
#   FLEDGE_OWNER=UID:GID hand-back.sh PATH...
#
# Docker's root is the computer's root, so whatever a container writes in a
# mounted folder, a folder it makes included, is root's, and the runner's
# next step, which is the account's, cannot write there. Run this as the
# container's last command, from a trap on EXIT so that a failed build
# hands back too. Nothing happens with no FLEDGE_OWNER, as under rootless
# podman, where a container's root is the account and a chown to the
# account's ID would take the files away.

set -eu

[ -z "${FLEDGE_OWNER:-}" ] || chown -hR "$FLEDGE_OWNER" "$@"
