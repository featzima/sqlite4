#!/bin/bash
# bench/run.sh [PHASE...]. Prints speed tables against SQLite 3.55.0, both running natively on this Mac.
# Without arguments it runs every phase that has a table. Fails if a gate is missed.
set -euo pipefail
cd "$(dirname "$0")/.."
if [ ! -x build/sqlite/arm64/sqlite3 ]; then
  tools/fetch_sqlite.sh
  tools/build_sqlite.sh build/sqlite/arm64
fi
[ $# -gt 0 ] || set -- $(ls bench | sed -n 's/^phase\([0-9]*\)\.py$/\1/p' | sort -n)
failed=0
for phase in "$@"; do
  printf '\n## Phase %s\n\n' "$phase"
  python3 "bench/phase$phase.py" || failed=1
done
exit $failed
