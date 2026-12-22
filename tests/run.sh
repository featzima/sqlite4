#!/bin/bash
# tests/run.sh arm64|x86_64 [CODEC TABLES SQL]. Compares answers with SQLite 3.55.0, using the builds for that processor.
# CODEC, TABLES and SQL are our builds of tests/codec, tests/tables and tests/sql. Without them, only the test tools and
# SQLite itself are checked.
# On the Mac use tests/arm64.sh, and for x86-64 use docker/run.sh diff.
set -euo pipefail
cd "$(dirname "$0")/.."
sqlite=build/sqlite/$1
[ -x "$sqlite/sql" ] && [ -z "$(find tests/codec tests/tables tests/sql -name '*.[ch]' -newer "$sqlite/sql")" ] ||
  tools/build_sqlite.sh "$sqlite"

source tests/parts.sh
part "The test tools notice planted mistakes" tests/selftest.sh "$sqlite"
part "SQLite passes the tests that ours will have to pass" tests/slt/run.sh "$sqlite/sqllogictest"
[ $# -lt 2 ] || part "Integers and rows" tests/codec/run.sh "$2" "$sqlite/codec"
[ $# -lt 3 ] || part "Whole tables" tests/tables/run.sh records "$3" "$sqlite/tables" "$sqlite/sqlite3"
[ $# -lt 4 ] || part "The tokens of SQL" tests/sql/run.sh tokens "$4" "$sqlite/sql"
report
