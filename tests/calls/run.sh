#!/bin/bash
# tests/calls/run.sh OURS [COUNT] [SEED]: checks the C library on one platform, through its C interface. OURS runs the
# program of this folder there: build/library/macos/codec, or a script of tests/calls/on. COUNT is the number of lines for
# each command of tests/codec, and a negative one leaves all comparisons out.
#
# If OURS runs elsewhere, database files go into the folder $FILES, and `$PUSH FOLDER` takes them there.
set -euo pipefail
cd "$(dirname "$0")/../.."
ours=$1 count=${2:-500000} seed=${3:-1} threads=${THREADS:-12000} sqlite=build/sqlite/arm64
work=$(mktemp -d "${FILES:-${TMPDIR:-/tmp}}/calls.XXXXXX")
trap 'rm -rf "$work"' EXIT
failed=0
if [ "$count" -ge 0 ]; then
  tests/codec/run.sh "$ours" $sqlite/codec "$count" "$seed" || failed=1
  tests/tables/run.sh values "$ours" $sqlite/tables $sqlite/sqlite3 "$seed" || failed=1
  LOOKUPS=${LOOKUPS:-$((count / 500))} tests/tables/run.sh lookups "$ours" $sqlite/tables $sqlite/sqlite3 "$seed" || failed=1
  tests/sql/run.sh columns "$ours" $sqlite/sql "$seed" $((count / 10)) || failed=1
fi

# Threads that the library didn't start leave nothing behind, also if they call it when they have nearly ended. Each one
# opens a database, too, whose first table has a record that needs more pages.
$sqlite/sqlite3 "$work/t.db" "CREATE TABLE t(a); CREATE TABLE u(a /* $(printf '%09000d' 0) */); CREATE INDEX i ON u(a);"
${PUSH:-true} "$work"
for command in threads late-calls; do
  printf '%s: ' $command
  "$ours" $command "$threads" "$work/t.db" < /dev/null 2>&1 || failed=1
done

# NULL is fine where the header says so. Anywhere else the program ends and names the function.
"$ours" nulls < /dev/null || failed=1
ends=0
for call in {1..30}; do
  ("$ours" nulls $call < /dev/null > "$work/out" 2> "$work/said"; exit $?) 2> /dev/null && status=0 || status=$?
  if [ $status -ne 0 ] && [ ! -s "$work/out" ] && grep -qx 'sqlite4_[a-z_]*: `[a-z]*` is NULL' "$work/said"; then
    ends=$((ends + 1))
  else
    echo "FAILED: a bad call with NULL ends with $status: $(head -c 200 "$work/said")"; failed=1
  fi
done
echo "$ends of 30 bad calls with NULL end the program with their message"
exit $failed
