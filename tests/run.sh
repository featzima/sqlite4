#!/bin/bash
# tests/run.sh arm64|x86_64. Compares answers with SQLite 3.55.0, using the builds for that processor.
# On the Mac use tests/arm64.sh, and for x86-64 use docker/run.sh diff.
set -euo pipefail
cd "$(dirname "$0")/.."
sqlite=build/sqlite/$1
[ -x "$sqlite/sqllogictest" ] || tools/build_sqlite.sh "$sqlite"

echo "== The test tools notice planted mistakes"
tests/selftest.sh "$sqlite"
echo "== SQLite passes the tests that ours will have to pass"
tests/slt/run.sh "$sqlite/sqllogictest"
