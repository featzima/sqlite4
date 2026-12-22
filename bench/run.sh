#!/bin/bash
# bench/run.sh [PHASE...]. Prints speed tables against SQLite 3.55.0. Without arguments it runs every phase that
# has a table. Fails if a gate is missed.
#
# Phase 1 is about the official x86-64 build in the container, phase 2 about this Mac and the Android emulator, and phase 3
# about all three.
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
    1) docker/run.sh bench 1 || failed=1 ;;
    2) for where in mac android; do python3 bench/phase2.py $where || failed=1; done ;;
    3) for where in mac android; do python3 bench/phase3.py $where || failed=1; done
       docker/run.sh bench 3 || failed=1 ;;
    *) python3 "bench/phase$phase.py" || failed=1 ;;
  esac
done
exit $failed
