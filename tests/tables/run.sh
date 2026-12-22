#!/bin/bash
# tests/tables/run.sh records|values OURS SQLITE SHELL [SEED]. Gives both programs the same database files: SQLite's own
# damaged test files, and new ones of every page size, whole and damaged. They take each page for a table's root, and read
# it. It also runs beside.py. Fails if any answer differs.
#
# With `records`, OURS is a build of tests/tables, and with `values` the program of tests/calls. SHELL is SQLite's sqlite3.
# $JOBS is how many processors it uses, and $PER_RUN how many files a program gets at once. If OURS runs elsewhere, the
# files go into the folder $FILES, and `$PUSH FOLDER` then takes them there.
set -euo pipefail
cd "$(dirname "$0")/../.."
export kind=$1 ours=$2 sqlite=$3 shell=$4 seed=${5:-1} parts=6 work PUSH=${PUSH:-true}
case $kind in
  records) commands=2 beside="rows" ;;
  values) commands=3 beside="show 5 300" ;;
  *) sed -n 's/^# \{0,1\}//p' "$0"; exit 2 ;;
esac
export beside
work=$(mktemp -d "${FILES:-${TMPDIR:-/tmp}}/tables.XXXXXX")
trap 'rm -rf "$work"' EXIT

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
  $PUSH "$folder"
  # `rows` prints every byte, so only small files get that.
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
  done < <(if [ "$kind" = records ]; then printf '%s\n' '9999M roots' '200k rows'
    else printf '%s\n' '9999M values 0 1' '9999M values 3 100' '9999M values 40 5000'; fi)
  rm -rf "$folder" "$folder".*
}
export -f one_part

{ echo "beside 0"
  for ((part = 0; part < parts; part++)); do echo "fuzz $part"; done
  for size in 512 1024 2048 4096 8192 16384 32768 65536; do echo "made $size"; done
} | xargs -P "${JOBS:-$(getconf _NPROCESSORS_ONLN)}" -n 2 bash -c 'set -euo pipefail; one_part "$1" "$2"' _ |
  awk -v wanted=$((14 * commands)) '/ files, [0-9]+ lines compared, 0 differ$/ { files += $1; lines += $3; parts++; next }
    /^[0-9]+ databases with files beside them, 0 wrong$/ { print; beside++; next }
    { print; other++ }
    / lines differ$/ { differ++ }
    END { printf "%d files and %d lines compared, %d of %d parts differ\n", files, lines, differ, wanted
          exit (other > 0 || parts != wanted || beside != 1) }'
