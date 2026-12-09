#!/usr/bin/env bash

# pin-watch.yml's one step, on a checkout of trunk with its history.
#
# It holds back each pin whose move was reverted on trunk
# (tasks/pin_hold.rb), in a commit of its own; asks every upstream for
# its newest release (tasks/pin_watch.rb), says what it found, and keeps
# it as tmp/pin-watch.json; and moves each pin that is behind in a commit
# of its own (tasks/pin_move.rb), once the move passes the checks that
# need no run of CI (tasks/pin_check.rb). A move of Ruby's master first
# keeps the day's snapshot as the pre-release its pins name. Each commit
# then passes the gate a person's push passes, bin/check and bundle exec
# rake, as it is made, so that a move that fails it is left out alone.
# It then pushes the commits to trunk and waits for nothing: trunk's next
# full run of CI proves them, and the build cop reverts a move that
# turned it red. A push that another push beat starts over on trunk's new
# tip.
#
# Last, it keeps one issue for each pin held back, titled "Pin held
# back: NAME VERSION", with the red run's failed log, and closes the
# issue of each hold that is gone.
#
# It exits 1, after doing all it can, when a person is needed: an
# upstream could not be read, a pin held for a person is overdue, a
# pin's line has ended, a pin could not be moved or failed its checks, a
# commit failed the gate, or trunk moved under every try to push.
#
# PIN_WATCH_PUSH=false keeps no snapshot and pushes nothing, so a
# snapshot's move fails its checks then. GH_TOKEN is the token gh uses,
# GITHUB_TOKEN the one GitHub's API is asked with for releases, and
# GITHUB_REPOSITORY the repository that keeps the snapshots and the
# issues.
set -euo pipefail

: "${GITHUB_REPOSITORY:?}"
push=${PIN_WATCH_PUSH:-true}
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
server=${GITHUB_SERVER_URL:-https://github.com}
bot=(-c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com")
title="Pin held back:"
status=0

mkdir -p tmp

# jq.exe writes CRLF, and a CR left on a name matches no file, tag, or
# heading. The script runs on Linux in the workflow, and on Windows in
# its test.
jq() {
  command jq "$@" | tr -d '\r'
}

say() {
  echo "$*" | tee -a "$summary"
}

# Shows a command's output, and puts it in the summary.
shown() {
  cat "$1"
  {
    echo '```'
    cat "$1"
    echo '```'
  } >>"$summary"
}

# Keeps each pre-release tmp/pin-keep.json asks for, unless one by that
# tag exists: the check that follows downloads the pinned copy from it
# and holds it to the SHA-256 the move took from upstream.
keep() {
  [ -s tmp/pin-keep.json ] || return 0
  if [ "$push" != true ]; then
    say "Kept nothing, as asked: $(jq -r 'map(.tag) | join(", ")' tmp/pin-keep.json)"
    return 0
  fi
  local tag
  while read -r tag; do
    gh release view "$tag" --repo "$GITHUB_REPOSITORY" >/dev/null 2>&1 && continue
    jq -r --arg tag "$tag" '.[] | select(.tag == $tag) | .notes' tmp/pin-keep.json >tmp/pin-keep-notes.md
    gh release create "$tag" --repo "$GITHUB_REPOSITORY" --prerelease --latest=false --target "$(git rev-parse HEAD)" \
      --title "$(jq -r --arg tag "$tag" '.[] | select(.tag == $tag) | .title' tmp/pin-keep.json)" \
      --notes-file tmp/pin-keep-notes.md "$(jq -r --arg tag "$tag" '.[] | select(.tag == $tag) | .file' tmp/pin-keep.json)"
  done < <(jq -r '.[].tag' tmp/pin-keep.json)
}

# Passes the commit just made, $1, through the gate a person's push
# passes (CONTRIBUTING.md): bin/check of that commit, then bundle exec
# rake, which may change no file, both without the step's tokens, which
# no check needs. Or else says why not, takes the commit back, and
# returns 1.
gate() {
  if env -u GH_TOKEN -u GITHUB_TOKEN ruby bin/check HEAD~1 >tmp/pin-gate.txt 2>&1 &&
    env -u GH_TOKEN -u GITHUB_TOKEN bundle exec rake >>tmp/pin-gate.txt 2>&1 &&
    changed=$(git status --porcelain) && echo "$changed" >>tmp/pin-gate.txt && [ -z "$changed" ]; then
    say "$1 passed bin/check and bundle exec rake."
    return 0
  fi
  tail -n 80 tmp/pin-gate.txt >tmp/pin-gate-end.txt
  shown tmp/pin-gate-end.txt
  echo "::error::$1 failed the gate before a push, or bundle exec rake changed a file; the end of its output is above"
  git reset --quiet --hard HEAD~1
  git clean --quiet -fd
  return 1
}

# Moves the pin $1, checks the move, and commits it; or else says why
# not, puts the checkout back, and returns 1.
move() {
  rm -f tmp/pin-move-message.txt tmp/pin-keep.json
  if ruby tasks/pin_move.rb tmp/pin-watch.json "$1" --message tmp/pin-move-message.txt --keep tmp/pin-keep.json >tmp/pin-move.txt 2>&1 &&
    bundle exec rake licensing >>tmp/pin-move.txt 2>&1 &&
    keep >>tmp/pin-move.txt 2>&1 &&
    ruby tasks/pin_check.rb tmp/pin-watch.json "$1" >>tmp/pin-move.txt 2>&1; then
    shown tmp/pin-move.txt
    git add --all
    git "${bot[@]}" commit --quiet --file tmp/pin-move-message.txt
    gate "The move of $1"
    return
  fi
  shown tmp/pin-move.txt
  echo "::error::$1 was not moved; tmp/pin-move.txt above says why"
  git reset --quiet --hard
  return 1
}

# Holds, watches, and moves, on the checkout as it is.
watch() {
  ruby tasks/pin_hold.rb >tmp/pin-holds.txt
  if [ -n "$(git status --porcelain runtime/upstreams.yml)" ]; then
    git add runtime/upstreams.yml
    git "${bot[@]}" commit --quiet --file - <<EOF
chore: hold back the pins whose moves were reverted

A move of each pin below was reverted on trunk, so the pin watch holds
it back from that release until its upstream releases a newer one:

$(sed 's/^/- /' tmp/pin-holds.txt)

Provenance: requested
EOF
    say "Holds: $(tr '\t\n' ' ;' <tmp/pin-holds.txt)"
    # A move without its hold could take a pin back to the release a
    # revert took it from.
    if ! gate "The hold"; then
      status=1
      return 0
    fi
  fi
  rm -f tmp/pin-watch.json
  local watched=0 name
  ruby tasks/pin_watch.rb tmp/pin-watch.json >tmp/pin-watch.txt || watched=$?
  shown tmp/pin-watch.txt
  [ "$watched" -eq 0 ] || [ "$watched" -eq 3 ] || status=1
  [ -f tmp/pin-watch.json ] || return 0
  for name in $(jq -r '.[] | select(.status == "newer") | .name' tmp/pin-watch.json); do
    move "$name" || status=1
  done
}

pushed=false
for _ in 1 2 3; do
  git fetch --quiet origin trunk
  git reset --quiet --hard FETCH_HEAD
  base=$(git rev-parse HEAD)
  status=0
  watch
  if [ "$(git rev-parse HEAD)" = "$base" ]; then
    say "Nothing to push."
    pushed=true
    break
  fi
  if [ "$push" != true ]; then
    say "Pushed nothing, as asked: $(git log --format=%s "$base..HEAD" | paste -sd ';' -)"
    break
  fi
  if git push --quiet origin HEAD:refs/heads/trunk; then
    say "Pushed to trunk: $(git log --format='%h %s' "$base..HEAD" | paste -sd ';' -)"
    pushed=true
    break
  fi
done
if [ "$pushed" != true ]; then
  [ "$push" != true ] && exit "$status"
  echo "::error::trunk moved under every try to push"
  exit 1
fi

# One issue for each hold trunk has now, opened once; and every open
# one whose hold is gone, closed.
ruby tasks/pin_hold.rb list >tmp/pin-holds.txt
gh issue list --repo "$GITHUB_REPOSITORY" --state all --limit 200 --search "in:title \"$title\"" --json number,title,state >tmp/pin-issues.json
while IFS=$'\t' read -r name version source; do
  heading="$title $name $version"
  jq -e --arg t "$heading" 'any(.[]; .title == $t)' tmp/pin-issues.json >/dev/null && continue
  {
    echo "The pin watch moved $name to $version, the move was reverted on trunk, and the watch holds the pin back from $version until $name releases a newer one (\`runtime/upstreams.yml\`, reverted)."
    echo
    case "$source" in
    "$server"/*/actions/runs/*)
      echo "The red run: $source"
      echo
      echo "The end of each failed step's log:"
      echo
      echo '```'
      gh run view "${source##*/}" --repo "$GITHUB_REPOSITORY" --log-failed 2>&1 | tail -n 150 | cut -c 1-300 || true
      echo '```'
      ;;
    *) echo "The revert names no red run: $server/$GITHUB_REPOSITORY/commit/$source" ;;
    esac
  } >tmp/pin-issue.md
  gh issue create --repo "$GITHUB_REPOSITORY" --title "$heading" --body-file tmp/pin-issue.md
done <tmp/pin-holds.txt
jq -r '.[] | select(.state == "OPEN") | [.number, .title] | @tsv' tmp/pin-issues.json | while IFS=$'\t' read -r number heading; do
  [[ "$heading" == "$title "* ]] || continue
  held=${heading#"$title "}
  awk -F '\t' -v held="$held" '$1 " " $2 == held { found = 1 } END { exit !found }' tmp/pin-holds.txt && continue
  gh issue close "$number" --repo "$GITHUB_REPOSITORY" --comment "Trunk no longer holds back ${held% *} from ${held##* } (\`runtime/upstreams.yml\` at $(git rev-parse HEAD))."
done
exit "$status"
