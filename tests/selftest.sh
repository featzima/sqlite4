#!/bin/bash
# tests/selftest.sh SQLITE_FOLDER. Checks that the test tools notice a planted mistake.
# A tool that can't fail proves nothing.
set -euo pipefail
cd "$(dirname "$0")/.."
sqlite=$1

# caught NAME TEXT COMMAND...: the command has to fail, and to say TEXT.
caught() {
  local name=$1 text=$2 said
  shift 2
  if said=$("$@" 2>&1); then
    echo "NOT NOTICED: $name"; exit 1
  fi
  [[ $said == *"$text"* ]] || { echo "$name failed for another reason: $said"; exit 1; }
  echo "noticed: $name"
}

caught "a wrong answer in sqllogictest" "1 files, 4 tests, 1 errors" \
  tests/slt/run.sh "$sqlite/sqllogictest" tests/slt/planted.test
caught "one different line of output" "1 of 3 lines differ, first line 2" \
  python3 tests/diff/compare.py "$sqlite/sqlite3 :memory:" "$sqlite/sqlite3 -nullvalue NULL :memory:" tests/diff/planted.sql
caught "a missing line of output" "1 of 4 lines differ, first line 4" \
  python3 tests/diff/compare.py cat "head -n 3" tests/diff/planted.sql
caught "a different exit status" "exit status 0 and 1" \
  python3 tests/diff/compare.py true false tests/diff/planted.sql
caught "one wrong line for each command of codec" "100000 lines compared, 4 of 4 parts differ" \
  tests/codec/run.sh tests/codec/planted.sh "$sqlite/codec" 1
caught "one wrong line for each 200 databases" "28 of 28 parts differ" \
  tests/tables/run.sh records tests/tables/planted.sh "$sqlite/tables" "$sqlite/sqlite3"
caught "one wrong line in fifty about lookups" "22 of 22 parts have a wrong answer" \
  env LOOKUPS=100 EVERY=50 tests/tables/run.sh lookups tests/tables/planted.sh "$sqlite/tables" "$sqlite/sqlite3"
for kind in tokens columns; do
  caught "one wrong line in the $kind of many texts" "4 of 4 parts differ" \
    env JOBS=3 tests/sql/run.sh $kind tests/sql/planted.sh "$sqlite/sql" 1 1000
done
