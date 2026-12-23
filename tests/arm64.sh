#!/bin/bash
# tests/arm64.sh. Compares our programs and the C library with SQLite, natively on this Mac. They come from the code
# that the proofs are about, so Docker has to run. The translator in between has no proof, so its own test runs too.
# Let the Mac do nothing else meanwhile, since some of these tests measure memory.
set -euo pipefail
cd "$(dirname "$0")/.."
tools/fetch_sqlite.sh
tools/fetch_sqllogictest.sh
tools/native.sh codec language tables sql calls
tools/library.sh macos
failed=0
tests/run.sh arm64 build/native/{codec,tables,sql} || failed=1

source tests/parts.sh
export JOBS=3
part "Integers and rows, with checks for what the proofs rule out" tests/codec/run.sh build/native/codec-checked build/sqlite/arm64/codec 100000 2
part "Whole tables, with those checks" tests/tables/run.sh records build/native/tables-checked build/sqlite/arm64/tables \
  build/sqlite/arm64/sqlite3 2
part "Lookups, with those checks" env LOOKUPS=300 tests/tables/run.sh lookups build/native/tables-checked build/sqlite/arm64/tables \
  build/sqlite/arm64/sqlite3 2
part "The tokens of SQL, with those checks" tests/sql/run.sh tokens build/native/sql-checked build/sqlite/arm64/sql 2
part "The C library" tests/calls/run.sh build/library/macos/codec 500000 3
part "The C library, with checks" env THREADS=200 tests/calls/run.sh build/library/macos/codec-checked 100000 4
part "The C library under the thread sanitizer" env THREADS=50 tests/calls/run.sh build/library/macos/codec-race -1
part "Mistakes around the C library are noticed" python3 tests/calls/planted.py
part "The translator" tests/language/run.sh calls
report || failed=1
exit $failed
