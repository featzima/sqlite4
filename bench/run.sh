#!/bin/bash
# bench/run.sh [PHASE...]. Prints speed tables against SQLite 3.55.0. Without arguments it runs every phase that
# has a table. Fails if a gate is missed.
#
# Phase 0 runs natively on this Mac. Phase 1 has no arm64 build yet, so both sides run in the x86-64 container.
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
  case $phase in
    1) docker/run.sh bench || failed=1 ;;
    *) python3 "bench/phase$phase.py" || failed=1 ;;
  esac
done
exit $failed
