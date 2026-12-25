#!/usr/bin/env bash

# The one step of docs.yml, run from the root of this repository's
# checkout, with the calling repository's trunk checked out in .caller:
# rewrites the Markdown files of the caller's folders to show the newest
# releases (tasks/release_docs.rb), commits the change, and pushes it to
# the caller's trunk. A push that another push beat starts over on
# trunk's new tip, up to three times. It writes pushed=true to
# GITHUB_OUTPUT when it pushed a commit, and pushed=false when the docs
# needed none.
#
# RELEASE_DOCS_RELEASES and RELEASE_DOCS_MASTER name the repositories
# whose releases hold rubies of Ruby's releases and of Ruby's master,
# RELEASE_DOCS_FOLDERS the caller's folders, separated by spaces,
# RELEASE_DOCS_PAGE the caller's page of what the rubies fail, skip, or
# lack, which the task writes whole, or nothing for no such page, and
# GITHUB_TOKEN the token GitHub's API is asked with, which reaches the
# task on standard input alone.
set -euo pipefail

: "${RELEASE_DOCS_RELEASES:?}" "${RELEASE_DOCS_MASTER:?}" "${RELEASE_DOCS_FOLDERS:?}"
caller=.caller
output=${GITHUB_OUTPUT:-/dev/null}
message=$PWD/tmp/release-docs-message.txt
bot=(-c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com")
# git gives up on a fetch or a push that moves less than 1 KB a second for
# a minute, where it would otherwise wait on the network for good.
network=(-c http.lowSpeedLimit=1000 -c http.lowSpeedTime=60)

# Fails unless the path $1 leads inside the caller's checkout.
inside() {
  case "/$1/" in
  //* | */../* | *\\*)
    echo "::error::$1 is not a path inside the calling repository"
    exit 1
    ;;
  esac
}

read -r -a folders <<<"$RELEASE_DOCS_FOLDERS"
paths=()
for folder in "${folders[@]}"; do
  inside "$folder"
  paths+=("$caller/$folder")
done
page=()
if [ -n "${RELEASE_DOCS_PAGE:-}" ]; then
  inside "$RELEASE_DOCS_PAGE"
  page=(--page "$caller/$RELEASE_DOCS_PAGE")
fi

mkdir -p tmp
for _ in 1 2 3; do
  echo "Fetching the calling repository's trunk" >&2
  git -C "$caller" "${network[@]}" fetch --quiet origin trunk
  git -C "$caller" reset --quiet --hard FETCH_HEAD
  rm -f "$message"
  printf '%s' "${GITHUB_TOKEN:-}" |
    env -u GITHUB_TOKEN ruby -r ./tasks/release_docs -e 'exit ReleaseDocs.main(ARGV)' -- --message "$message" ${page[@]+"${page[@]}"} "$RELEASE_DOCS_RELEASES" "$RELEASE_DOCS_MASTER" "${paths[@]}"
  if [ -z "$(git -C "$caller" status --porcelain)" ]; then
    echo "pushed=false" >>"$output"
    exit 0
  fi
  git -C "$caller" add --all
  git -C "$caller" "${bot[@]}" commit --quiet --file "$message"
  echo "Pushing to the calling repository's trunk: $(git -C "$caller" log -1 --format='%h %s')" >&2
  if git -C "$caller" "${network[@]}" push --quiet origin HEAD:refs/heads/trunk; then
    echo "pushed=true" >>"$output"
    exit 0
  fi
done
echo "::error::trunk moved under every try to push"
exit 1
