#!/bin/bash
# tests/calls/run.sh OURS [COUNT] [SEED]: checks the C library on one platform, through its C interface. OURS runs the
# program of codec.c there: build/library/macos/codec, or a script of tests/calls/on. COUNT is the number of lines for
# each command of tests/codec, and a negative one leaves that comparison out.
set -euo pipefail
cd "$(dirname "$0")/../.."
ours=$1 count=${2:-500000} seed=${3:-1} threads=${THREADS:-12000}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0
[ "$count" -lt 0 ] || tests/codec/run.sh "$ours" build/sqlite/arm64/codec "$count" "$seed" || failed=1

# Threads that the library didn't start leave nothing behind, also if they call it when they have nearly ended.
for command in threads late-calls; do
  printf '%s: ' $command
  "$ours" $command "$threads" < /dev/null 2>&1 || failed=1
done

# NULL is fine where the header says so. Anywhere else the program ends and names the function.
"$ours" nulls < /dev/null || failed=1
ends=0
for call in 1 2 3 4 5 6 7 8 9; do
  ("$ours" nulls $call < /dev/null > "$work/out" 2> "$work/said"; exit $?) 2> /dev/null && status=0 || status=$?
  if [ $status -ne 0 ] && [ ! -s "$work/out" ] && grep -qx 'sqlite4_[a-z_]*: `[a-z]*` is NULL' "$work/said"; then
    ends=$((ends + 1))
  else
    echo "FAILED: a bad call with NULL ends with $status: $(head -c 200 "$work/said")"; failed=1
  fi
done
echo "$ends of 9 bad calls with NULL end the program with their message"
exit $failed
