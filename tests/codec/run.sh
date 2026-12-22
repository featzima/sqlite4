#!/bin/bash
# tests/codec/run.sh OURS SQLITE [COUNT] [SEED]. Gives both programs the same COUNT generated lines for each of the
# four commands, and fails if any answer differs. By default that is a million integers and a million rows. $JOBS is how
# many processors it uses.
set -euo pipefail
cd "$(dirname "$0")/../.."
export ours=$1 sqlite=$2
count=${3:-500000}
export seed=${4:-1} size=25000 work
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

for kind in read-varints write-varints read-rows write-rows; do
  for ((part = 0; part * size < count; part++)); do echo "$kind $part"; done
done | xargs -P "${JOBS:-$(getconf _NPROCESSORS_ONLN)}" -n 2 bash -c '
  cases=$work/$1-$2
  python3 tests/codec/cases.py "$1" "$seed-$2" "$size" > "$cases"
  python3 tests/diff/compare.py "$ours $1" "$sqlite $1" "$cases" > "$cases.said" 2>&1 ||
    echo "  the same lines again: python3 tests/codec/cases.py $1 $seed-$2 $size" >> "$cases.said"
  rm "$cases"' _

cat "$work"/*.said | awk '
  /inputs, [0-9]+ lines compared, [0-9]+ inputs differ$/ { parts++; lines += $3; differ += $6; next }
  { print; other++ }
  END { printf "%d lines compared, %d of %d parts differ\n", lines, differ, parts; exit (differ > 0 || other > 0 || !parts) }'

# The longest record that SQLite allows, and one byte more
for blob in 999999994 999999995; do
  left=$("$ours" longest $blob) right=$("$sqlite" longest $blob)
  echo "a blob of $blob bytes: $left"
  [ "$left" = "$right" ] || { echo "but SQLite says: $right"; exit 1; }
done
