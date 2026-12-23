#!/usr/bin/env bash

# The one step of pin-watch.yml, which watches this repository's own
# pins, and of pins.yml, which watches a calling repository's; run from
# the root of this repository's checkout, with the checkout whose pins
# move on trunk with its history.
#
# In a calling repository's checkout, it first moves the caller's pin of
# outfit-rb/build-tools to the newest release of its line
# (tasks/tools_pin.rb), and then the caller's submodule of
# outfit-rb/patches to the newest commit of patches' trunk whose CI
# passed (tasks/patches_pin.rb), each in a commit of its own, so that CI
# builds each move after them with that release and those patches.
#
# It holds back each pin whose move was reverted on trunk
# (tasks/pin_hold.rb), in a commit of its own here, and for the run in a
# caller's; asks every upstream for its newest release
# (tasks/pin_watch.rb), says what it found, and keeps it as
# tmp/pin-watch.json; and moves each pin that is behind in a commit of
# its own (tasks/pin_move.rb), once the move passes the checks that need
# no run of CI (tasks/pin_check.rb). Here, each commit then passes the
# gate a person's push passes, bin/check and bundle exec rake, as it is
# made, so that a move that fails it is left out alone; a caller has no
# gate but its CI. It then pushes the commits to trunk and waits for
# nothing: trunk's next full run of CI proves them, and the build cop
# reverts a move that turned it red. A push that another push beat
# starts over on trunk's new tip.
#
# Last, it keeps one issue for each pin held back, titled "Pin held
# back: NAME VERSION", with the red run's failed log, and closes the
# issue of each hold that is gone: in a caller, the holds of its pin of
# build-tools and its submodule of patches too, which no file of inputs/
# lists. A release held again after its issue was closed, by a revert
# that no issue of it names, gets a new one.
#
# It exits 1, after doing all it can, when a person is needed: an
# upstream could not be read, a pin held for a person is overdue, a
# pin's line has ended, a pin could not be moved or failed its checks, a
# commit failed the gate, the pin of build-tools could not be read or
# has a release beyond its line, the submodule of patches could not be
# read or no newest commit of patches' trunk passed its CI, or trunk
# moved under every try to push.
#
# PIN_WATCH_CALLER is the path of a calling repository's checkout, whose
# pins move, with PIN_WATCH_CHANGELOG the path of its changelog there
# (CHANGELOG.md), and PIN_WATCH_LEAVE the upstreams the watch leaves, by
# name, separated by spaces; empty watches this checkout's own pins.
# The calling repository's checkout has to push with a token that may
# change a workflow, since the move of build-tools changes them.
# PIN_WATCH_PUSH=false pushes nothing. GH_TOKEN is the token gh uses,
# GITHUB_TOKEN the one GitHub's API is asked with for releases, and
# GITHUB_REPOSITORY the repository that keeps the issues.
set -euo pipefail

: "${GITHUB_REPOSITORY:?}"
push=${PIN_WATCH_PUSH:-true}
caller=${PIN_WATCH_CALLER:-}
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
server=${GITHUB_SERVER_URL:-https://github.com}
bot=(-c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com")
title="Pin held back:"
status=0

# The checkout whose pins move, and what the tasks are told of it.
checkout=.
calling=()
changelog=()
leave=()
holds="\`inputs/upstreams.yml\`, reverted"
if [ -n "$caller" ]; then
  checkout=$caller
  calling=(--caller "$caller")
  # The changelog's path has to lead inside the caller's checkout.
  case "/${PIN_WATCH_CHANGELOG:-CHANGELOG.md}/" in
  //* | */../* | *\\*)
    echo "::error::${PIN_WATCH_CHANGELOG} is not a path inside the calling repository"
    exit 1
    ;;
  esac
  changelog=(--changelog "${PIN_WATCH_CHANGELOG:-CHANGELOG.md}")
  read -r -a names <<<"${PIN_WATCH_LEAVE:-}"
  for name in "${names[@]}"; do
    leave+=(--leave "$name")
  done
  holds="the reverts in this repository's history"
fi

mkdir -p tmp

# git in the checkout whose pins move.
pins() {
  git -C "$checkout" "$@"
}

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

# Passes the commit just made, $1, through the gate a person's push
# passes (CONTRIBUTING.md): bin/check of that commit, then bundle exec
# rake, which may change no file, both without the step's tokens, which
# no check needs. Or else says why not, takes the commit back, and
# returns 1. A calling repository has no gate but its CI.
gate() {
  if [ -n "$caller" ]; then
    say "$1 is committed, and trunk's next run of CI builds it: $GITHUB_REPOSITORY has no gate before a push."
    return 0
  fi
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

# Moves a pin of a calling repository's that no file of inputs/ holds,
# the one named $2, with the task $1, and commits the move; or else says
# why not, and sets status 1. The task exits 3 when it moved the pin, 0
# when the pin stays, and 1, after any move, when a person is needed.
moved_by() {
  local found=0
  rm -f tmp/task-move-message.txt
  ruby "$1" "${calling[@]}" "${changelog[@]}" --message tmp/task-move-message.txt >tmp/task-pin.txt 2>&1 || found=$?
  shown tmp/task-pin.txt
  case "$found" in
  0) return 0 ;;
  1) status=1 ;;
  esac
  [ -n "$(pins status --porcelain)" ] || return 0
  pins add --all
  pins "${bot[@]}" commit --quiet --file "$PWD/tmp/task-move-message.txt"
  gate "The move of $2" || status=1
}

# Moves the pin $1, checks the move, and commits it; or else says why
# not, puts the checkout back, and returns 1.
move() {
  rm -f tmp/pin-move-message.txt
  if ruby tasks/pin_move.rb tmp/pin-watch.json "$1" "${calling[@]}" "${changelog[@]}" --message tmp/pin-move-message.txt >tmp/pin-move.txt 2>&1 &&
    ruby tasks/pin_check.rb tmp/pin-watch.json "$1" "${calling[@]}" >>tmp/pin-move.txt 2>&1; then
    shown tmp/pin-move.txt
    pins add --all
    pins "${bot[@]}" commit --quiet --file "$PWD/tmp/pin-move-message.txt"
    gate "The move of $1"
    return
  fi
  shown tmp/pin-move.txt
  echo "::error::$1 was not moved; tmp/pin-move.txt above says why"
  pins reset --quiet --hard
  return 1
}

# Holds, watches, and moves, on the checkout as it is.
watch() {
  if [ -n "$caller" ]; then
    moved_by tasks/tools_pin.rb build-tools
    moved_by tasks/patches_pin.rb patches
  fi
  ruby tasks/pin_hold.rb "${calling[@]}" >tmp/pin-holds.txt
  if [ -z "$caller" ] && [ -n "$(git status --porcelain inputs/upstreams.yml)" ]; then
    git add inputs/upstreams.yml
    git "${bot[@]}" commit --quiet --file - <<EOF
chore: hold back the pins whose moves were reverted

A move of each pin below was reverted on trunk, so the pin watch holds
it back from that release until its upstream releases a newer one:

$(sed 's/^/- /' tmp/pin-holds.txt)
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
  ruby tasks/pin_watch.rb tmp/pin-watch.json "${calling[@]}" "${leave[@]}" >tmp/pin-watch.txt || watched=$?
  shown tmp/pin-watch.txt
  [ "$watched" -eq 0 ] || [ "$watched" -eq 3 ] || status=1
  [ -f tmp/pin-watch.json ] || return 0
  for name in $(jq -r '.[] | select(.status == "newer") | .name' tmp/pin-watch.json); do
    move "$name" || status=1
  done
}

pushed=false
for _ in 1 2 3; do
  pins fetch --quiet origin trunk
  pins reset --quiet --hard FETCH_HEAD
  base=$(pins rev-parse HEAD)
  status=0
  watch
  if [ "$(pins rev-parse HEAD)" = "$base" ]; then
    say "Nothing to push."
    pushed=true
    break
  fi
  if [ "$push" != true ]; then
    say "Pushed nothing, as asked: $(pins log --format=%s "$base..HEAD" | paste -sd ';' -)"
    break
  fi
  if pins push --quiet origin HEAD:refs/heads/trunk; then
    say "Pushed to trunk: $(pins log --format='%h %s' "$base..HEAD" | paste -sd ';' -)"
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
if [ -n "$caller" ]; then
  ruby tasks/tools_pin.rb "${calling[@]}" --held >>tmp/pin-holds.txt || status=1
  ruby tasks/patches_pin.rb "${calling[@]}" --held >>tmp/pin-holds.txt || status=1
fi
gh issue list --repo "$GITHUB_REPOSITORY" --state all --limit 200 --search "in:title \"$title\"" --json number,title,state,body >tmp/pin-issues.json
while IFS=$'\t' read -r name version source; do
  heading="$title $name $version"
  # The tasks end each line with CRLF on Windows, where the script's test
  # runs.
  source=${source%$'\r'}
  # An open issue of this hold, or a closed one that names this red run
  # or revert at the end of a line.
  jq -e --arg t "$heading" --arg s "$source" 'any(.[]; .title == $t and (.state == "OPEN" or ((.body | gsub("\r"; "")) + "\n" | contains($s + "\n"))))' tmp/pin-issues.json >/dev/null && continue
  ends="$name has a newer one"
  if [ -n "$caller" ] && [ "$name" = ruby ]; then
    ends="$ends, or this repository's submodule of outfit-rb/patches or its pin of outfit-rb/build-tools moves"
  fi
  {
    echo "The pin watch moved $name to $version, the move was reverted on trunk, and the watch holds the pin back from $version until $ends ($holds)."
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
  gh issue close "$number" --repo "$GITHUB_REPOSITORY" --comment "Trunk no longer holds back ${held% *} from ${held##* } ($holds, at $(pins rev-parse HEAD))."
done
exit "$status"
