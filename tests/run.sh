#!/bin/bash
# tests/run.sh arm64|x86_64 [OURS]. Compares answers with SQLite 3.55.0, using the builds for that processor.
# OURS is our build of tests/codec. Without it, only the test tools and SQLite itself are checked.
# On the Mac use tests/arm64.sh, and for x86-64 use docker/run.sh diff.
set -euo pipefail
cd "$(dirname "$0")/.."
sqlite=build/sqlite/$1
[ -x "$sqlite/codec" ] && [ "$sqlite/codec" -nt tests/codec/sqlite.c ] || tools/build_sqlite.sh "$sqlite"

# The parts don't depend on each other, so they run at the same time. Their reports come in order.
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
titles=() running=()
part() {
  "${@:2}" > "$out/${#titles[@]}" 2>&1 &
  running+=($!)
  titles+=("$1")
}
part "The test tools notice planted mistakes" tests/selftest.sh "$sqlite"
part "SQLite passes the tests that ours will have to pass" tests/slt/run.sh "$sqlite/sqllogictest"
[ $# -lt 2 ] || part "Integers and rows" tests/codec/run.sh "$2" "$sqlite/codec"

failed=0
for i in "${!titles[@]}"; do
  verdict=passed
  wait "${running[i]}" || { verdict=FAILED; failed=1; }
  echo "== ${titles[i]}: $verdict"
  cat "$out/$i"
done
exit $failed
