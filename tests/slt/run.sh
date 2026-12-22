#!/bin/bash
# tests/slt/run.sh RUNNER [FILE...]. Runs sqllogictest files, several at once, and fails on any
# wrong answer. Without files: select1 to select5.
set -euo pipefail
cd "$(dirname "$0")/../.."
export runner=$1 out
shift
[ $# -gt 0 ] || set -- build/downloads/sqllogictest/test/select{1,2,3,4,5}.test
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT

# Every run needs its own database: the runner's default is one test.db in the current folder.
printf '%s\n' "$@" | xargs -P "${JOBS:-6}" -n 1 bash -c '
  name=${1//\//_}
  "$runner" --verify --connection :memory: "$1" > "$out/$name.wrong" 2> "$out/$name.summary" || true
  grep -q "errors out of" "$out/$name.summary" || echo "$1: the runner stopped early" >> "$out/$name.summary"' _

for wrong in "$out"/*.wrong; do head -n 3 "$wrong"; done
# The runner exits with the number of errors modulo 256, so its summary line decides.
cat "$out"/*.summary | awk '
  /^[0-9]+ errors out of [0-9]+ tests in .* skipped\.$/ {
    files++; errors += $1; tests += $5; skipped += $(NF - 1)
    next
  }
  { print; broken++ }
  END {
    printf "%d files, %d tests, %d errors, %d skipped\n", files, tests, errors, skipped
    exit (errors > 0 || broken > 0 || files == 0)
  }'
