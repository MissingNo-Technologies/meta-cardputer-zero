#!/usr/bin/env bash
# Commit checks for patches to the layer: every commit carries a Signed-off-by
# line from its author (Developer Certificate of Origin) and a subject of at
# most 90 characters (OE-core's patchtest limit). TAP output.
#
#   tests/check-commits.sh [RANGE]      (default: the whole history)
#   tests/check-commits.sh origin/wrynose..HEAD
set -uo pipefail
RANGE="${1:-HEAD}"
# Resolve the range first: inside the process substitution below a git error
# would not fail the script. An empty but valid range is fine (0 commits).
if ! commits=$(git rev-list --reverse --no-merges "$RANGE"); then
  echo "Bail out! cannot list commits in '$RANGE'"
  exit 2
fi
n=0; fail=0
while read -r c; do
  n=$((n + 1))
  author=$(git log -1 --format='%an <%ae>' "$c")
  subject=$(git log -1 --format='%s' "$c")
  problems=""
  git log -1 --format='%(trailers:key=Signed-off-by,valueonly)' "$c" | grep -qxF "$author" \
    || problems="no Signed-off-by: $author"
  [ "${#subject}" -le 90 ] || problems="${problems:+$problems; }subject longer than 90 characters"
  if [ -z "$problems" ]; then
    echo "ok $n - ${c:0:12} $subject"
  else
    echo "not ok $n - ${c:0:12} $subject"; echo "#   $problems"; fail=1
  fi
done < <(printf '%s\n' "$commits" | sed '/^$/d')
echo "1..$n"
exit $fail
