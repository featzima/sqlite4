#!/bin/bash
# tests/sql/run.sh tokens|columns OURS SQLITE [SEED] [COUNT]. Gives both programs the same texts of SQL: random ones, and
# those in SQLite's own test files. Fails if any answer differs. COUNT is how many random texts each processor gets.
#
#   tokens    OURS is a build of this folder. Both split each text into tokens.
#   columns   OURS is the program of tests/calls. Both say what the texts that SQLite keeps for its tables mean. If OURS
#             runs elsewhere, the files go into the folder $FILES, and `$PUSH FOLDER` then takes them there.
set -euo pipefail
cd "$(dirname "$0")/../.."
export kind=$1 ours=$2 sqlite=$3 seed=${4:-1} count=${5:-100000} work PUSH=${PUSH:-true}
work=$(mktemp -d "${FILES:-${TMPDIR:-/tmp}}/sql.XXXXXX")
trap 'rm -rf "$work"' EXIT
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN)}

one_part() {
  local folder=$work/$1 what=tables lines
  mkdir "$folder"
  [ "$kind" = columns ] || what=tokens
  if [ "$1" = suite ]; then
    python3 -I tests/sql/texts.py suite build/downloads/src/sqlite-src-3550000/test "$folder/texts" $what
  else
    python3 -I tests/sql/texts.py $what "$folder/texts" "$seed-$1" "$count"
  fi
  if [ "$kind" = columns ]; then
    "$sqlite" columns "$folder/texts" "$folder/stored" > "$folder.sqlite"
    mv "$folder/stored" "$folder/texts"
    $PUSH "$folder"
  else
    "$sqlite" tokens "$folder/texts" > "$folder.sqlite"
  fi
  "$ours" "$kind" "$folder/texts" < /dev/null > "$folder.ours" || echo "$1: ours stopped with status $?"
  lines=$(($(wc -l < "$folder.sqlite")))
  if cmp -s "$folder.ours" "$folder.sqlite"; then
    echo "$lines texts compared, 0 differ"
  else
    echo "$1: $(diff "$folder.ours" "$folder.sqlite" | grep -c '^>') of $lines texts differ, such as this one:"
    paste -d '\t' "$folder.ours" "$folder.sqlite" <(tr '\n\0\t' ' \n ' < "$folder/texts") |
      awk -F '\t' '$1 != $2 { printf "  %s\n  ours   %s\n  SQLite %s\n", $3, $1, $2; if (++n == 5) exit }' | cut -c 1-600
  fi
  rm -rf "$folder" "$folder".*
}
export -f one_part

{ echo suite; seq 1 "$jobs"; } | xargs -P "$jobs" -n 1 bash -c 'set -euo pipefail; one_part "$1"' _ |
  awk -v wanted=$((jobs + 1)) '/^[0-9]+ texts compared, 0 differ$/ { texts += $1; parts++; next }
    { print; other++ }
    END { printf "%d texts compared, %d of %d parts differ\n", texts, wanted - parts, wanted
          exit (other > 0 || parts != wanted || texts == 0) }'
