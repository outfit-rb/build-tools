#!/usr/bin/env bash

# licensing-record.yml's step, once a run of ci.yml on trunk passed. Takes
# runtime/audited.yml from DIR, the run's licensing-record artifact, which
# the run wrote from the runtimes it built or took, writes
# docs/reference/licensing.md from it on trunk's tip (tasks/licensing_page.rb,
# which keeps of the record only what the tip's runtime/licenses.yml asks
# for), and pushes the two files to trunk in a commit of their own when
# they differ from the tip's. RUN is the run's ID, and COMMIT the commit it
# checked.
#
#   .github/scripts/licensing-record.sh RUN COMMIT DIR
#
# The page is written on the tip rather than taken from the run, which
# wrote it on COMMIT: a later commit may have changed the license map or
# the page's prose. Runs end out of order, as a run attempted again does,
# so a run of a commit older than the one the tip's record came from, as
# its Audited-commit trailer names it, pushes nothing. The push uses
# origin's credentials, the run's token, so it starts no workflow: the
# next push's run checks the two files with the commits before it.
set -euo pipefail

run=${1:?usage: licensing-record.sh RUN COMMIT DIR}
commit=${2:?usage: licensing-record.sh RUN COMMIT DIR}
dir=${3:?usage: licensing-record.sh RUN COMMIT DIR}
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
url=${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-setdef/Fledge}/actions/runs/$run
bot=(-c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com")
files=(docs/reference/licensing.md runtime/audited.yml)

for _ in 1 2 3; do
  git fetch --quiet origin trunk
  git checkout --quiet --detach FETCH_HEAD
  recorded=$(git log -1 --format='%(trailers:key=Audited-commit,valueonly)' --grep='^Audited-commit: ' HEAD | head -n 1)
  if [ -n "$recorded" ] && [ "$recorded" != "$commit" ] && git merge-base --is-ancestor "$commit" "$recorded" 2>/dev/null; then
    echo "Trunk's licensing record comes from $recorded, a later commit than run $run's $commit, so this run writes none." | tee -a "$summary"
    exit 0
  fi
  cp "$dir/audited.yml" runtime/audited.yml
  ruby tasks/licensing_page.rb
  if git diff --quiet -- "${files[@]}"; then
    echo "Trunk's tip $(git rev-parse --short HEAD) holds the licensing record that run $run wrote." | tee -a "$summary"
    exit 0
  fi
  git add -- "${files[@]}"
  git "${bot[@]}" commit --quiet --file - <<EOF
docs(licensing): write the licensing record from run $run's runtimes

Run $run passed on $commit, and the runtimes it built or took
hold what runtime/audited.yml did not record, as a move of a pin can
leave them. Only CI builds every platform's runtime, so
licensing-record.yml took runtime/audited.yml from the run and wrote
docs/reference/licensing.md from it.

Audited-commit: $commit
Licensing-run: $url
Provenance: requested
EOF
  if git push --quiet origin HEAD:refs/heads/trunk; then
    echo "Pushed the licensing record that run $run wrote to trunk as $(git rev-parse HEAD)." | tee -a "$summary"
    exit 0
  fi
done
echo "::error::trunk moved under every try to push the licensing record that run $run wrote; the next run on trunk that passes writes it"
exit 1
