#!/bin/bash
# tests/tables/run.sh records|values|lookups OURS SQLITE SHELL [SEED]. Gives both programs the same database files:
# SQLite's own damaged test files, and new ones of every page size, whole and damaged. Fails if any answer differs.
#
#   records   They take each page for the root of a table and of an index, and give its records. OURS is a build of
#             tests/tables. It also runs beside.py.
#   values    The same with the values of each row. OURS is the program of tests/calls.
#   lookups   They look up rows in the tables and indexes that the files have, $LOOKUPS in each, and then 30 times as many in
#             the whole files. OURS may be both. Here ours may also say that a file is damaged where SQLite doesn't notice it.
#             lookups.py, beside this file, has the rules.
#
# SHELL is SQLite's sqlite3.
# $JOBS is how many processors it uses, and $PER_RUN how many files a program gets at once. If OURS runs elsewhere, the
# files go into the folder $FILES, and `$PUSH FOLDER` then takes them there.
set -euo pipefail
cd "$(dirname "$0")/../.."
export kind=$1 ours=$2 sqlite=$3 shell=$4 seed=${5:-1} parts=6 work PUSH=${PUSH:-true}
case $kind in
  records) wanted=28 beside="rows" ;;
  values) wanted=42 beside="show 5 300" ;;
  lookups) wanted=22 beside= ;;
  *) sed -n 's/^# \{0,1\}//p' "$0"; exit 2 ;;
esac
export beside
work=$(mktemp -d "${FILES:-${TMPDIR:-/tmp}}/tables.XXXXXX")
trap 'rm -rf "$work"' EXIT

# lookups FOLDER COUNT SEED
lookups() { TMPDIR=$work python3 -I tests/tables/lookups.py "$ours" "$sqlite" "$shell" "$1" 5 1000 "$2" "$3" || echo "$1: failed"; }
export -f lookups

one_part() {
  local from=$1 which=$2 folder=$work/$1-$2 it
  if [ "$from" = beside ]; then
    # shellcheck disable=SC2086
    TMPDIR=$work python3 -I tests/tables/beside.py "$ours" "$sqlite" "$shell" $beside || echo "beside: failed"
    return
  fi
  if [ "$from" = fuzz ]; then
    python3 -I tests/tables/databases.py fuzz "$folder" "$which" $parts
  else
    python3 -I tests/tables/databases.py made "$folder" "$seed" "$which" "$shell"
  fi
  if [ "$kind" = lookups ]; then
    lookups "$folder" "${LOOKUPS:-1000}" "$seed"
    if [ "$from" = made ]; then
      rm -f "$folder"/*-damaged*.db
      lookups "$folder" $((30 * ${LOOKUPS:-1000})) $((seed + 1000))
    fi
    rm -rf "$folder" "$folder".*
    return
  fi
  $PUSH "$folder"
  # `rows` prints every byte, so files that aren't small go without it. With large pages each file takes some 100 KB.
  while read -r size command; do
    find "$folder" -name '*.db' ${size:+-size -$size} | sort > "$folder.files"
    # shellcheck disable=SC2016,SC2086
    for it in ours sqlite; do
      xargs -n "${PER_RUN:-200}" "${!it}" $command < "$folder.files" > "$folder.$it" 2> "$folder.$it-said" ||
        { echo "$it stopped with status $?: $(tail -n 1 "$folder.$it-said")"; echo "$from $which: failed"; return; }
    done
    if cmp -s "$folder.ours" "$folder.sqlite"; then
      echo "$(($(wc -l < "$folder.files"))) files, $(($(wc -l < "$folder.sqlite"))) lines compared, 0 differ"
    else
      diff "$folder.ours" "$folder.sqlite" | cut -c 1-200 | head -n 5 || true
      echo "$from $which, $command: $(diff "$folder.ours" "$folder.sqlite" | grep -c '^>') lines differ"
    fi
  done < <(if [ "$kind" = records ]; then printf '%s\n' '9999M roots' '800k rows'
    else printf '%s\n' '9999M values 0 1' '9999M values 3 100' '9999M values 40 5000'; fi)
  rm -rf "$folder" "$folder".*
}
export -f one_part

{ [ "$kind" = lookups ] || echo "beside 0"
  for ((part = 0; part < parts; part++)); do echo "fuzz $part"; done
  for size in 512 1024 2048 4096 8192 16384 32768 65536; do echo "made $size"; done
} | xargs -P "${JOBS:-$(getconf _NPROCESSORS_ONLN)}" -n 2 bash -c 'set -euo pipefail; one_part "$1" "$2"' _ |
  awk -v wanted=$wanted -v kind="$kind" '/ files, [0-9]+ lines compared, 0 differ$/ { files += $1; lines += $3; parts++; next }
    / files, [0-9]+ lookups, 0 wrong, [0-9]+ refused after damage, [0-9]+ without order$/ {
      files += $1; lookups += $3; refused += $7; unsure += $11; parts++; next }
    /^[0-9]+ databases with files beside them, 0 wrong$/ { print; beside++; next }
    { print; other++ }
    / lines differ$/ { differ++ }
    END { if (kind == "lookups") printf "%d lookups in %d files compared, %d of %d parts have a wrong answer. Only ours reports damage in %d, and in %d the index has no order\n",
            lookups, files, wanted - parts, wanted, refused, unsure
          else printf "%d files and %d lines compared, %d of %d parts differ\n", files, lines, differ, wanted
          exit (other > 0 || parts != wanted || beside != (kind != "lookups")) }'
