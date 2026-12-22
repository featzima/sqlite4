#!/bin/bash
# tests/language/run.sh [NAME...]: checks tools/translate, which no proof covers.
#
# Rattle's own compiler is the judge, since proofs cover it down to the machine code. This folder's program prints
# what each part of the language does on values that are easy to get wrong. The official x86-64 build and our native
# ones have to print the same. The programs NAME of tests/ and the C library may only use what one of the compared runs
# has reached. First run: tools/native.sh language codec tables sql calls NAME..., then tools/library.sh macos
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
ours=build/native/language
fail() { echo "FAILED: $1"; failed=1; }
official() { docker exec --interactive --workdir /src sqlite4 bazel-bin/tests/language/language "$@"; }

official > "$work/official" & all=$!
official threads > "$work/official-threads"
wait $all
echo "the official build prints $(wc -l < "$work/official" | tr -d ' ') lines"

same_text() {
  local failed=0 race
  tools/translate/cc.sh fast -O1 -fsanitize=thread -Wno-frame-larger-than -o "$work/race" $ours.c & race=$!
  same() {
    local title=$1 expected=$2
    shift 2
    if "$@" > "$work/text" 2> "$work/text-said" < /dev/null && cmp "$work/text" "$expected"; then
      echo "the same text: $title"
    else
      fail "$title"; head -5 "$work/text-said"
    fi
  }
  same "the fast build" "$work/official" $ours
  same "the build that checks what proofs rule out" "$work/official" $ours-checked
  same "the build that notes what it runs" "$work/official" env RT_USED="$work/language.used" $ours-uses
  wait $race
  same "threads, under the thread sanitizer" "$work/official-threads" "$work/race" threads
  return $failed
}

# The system's words for a signal and the status differ, but a program has to say the same and stop.
same_ends() {
  local failed=0 way status their_status
  for way in panic bounds overflow unwrap abort deep memory input; do
    status=0 their_status=0
    # With / as its input, a program can't read.
    # The shells' own words about a signal go to /dev/null.
    (RT_USED="$work/$way.used" $ours-uses $way < / > "$work/out" 2> "$work/said"; exit $?) 2> /dev/null || status=$?
    docker exec --workdir /src sqlite4 bash -c "exec 3>&2 2> /dev/null; bazel-bin/tests/language/language $way < / 2>&3; exit \$?" \
      > "$work/their_out" 2> "$work/their_said" || their_status=$?
    [ $way != memory ] || : > "$work/their_said"  # Rosetta's own message
    [ $way != memory ] || : > "$work/said"
    if cmp "$work/out" "$work/their_out" && cmp "$work/said" "$work/their_said" && [ $((status > 0)) = $((their_status > 0)) ]; then
      echo "the same end: $way"
    else
      fail "$way ends differently: status $status and $their_status"
    fi
  done
  return $failed
}

# Mistakes in the translator are noticed.
planted() { python3 tests/language/planted.py build/mir/language.mir "$work/official" "$work/official-threads"; }

# Runs of codec, tables and sql count too, since their tests compare them with SQLite's. So do those of the C library.
codec_uses() {
  local kind
  for kind in read-varints write-varints read-rows write-rows; do
    python3 tests/codec/cases.py $kind uses 25000 | RT_USED="$work/codec-$kind.used" build/native/codec-uses $kind > /dev/null
  done
}

tables_uses() {
  local sqlite=build/sqlite/arm64 library=build/library/macos/codec-uses files=$work/databases
  python3 -I tests/tables/databases.py made "$files" uses 1024 $sqlite/sqlite3
  RT_USED="$work/tables.used" build/native/tables-uses roots "$files"/*.db > /dev/null
  RT_USED="$work/tables.used" python3 -I tests/tables/beside.py build/native/tables-uses $sqlite/tables $sqlite/sqlite3 rows
  RT_USED="$work/library.used" $library values 5 3000 "$files"/*.db > /dev/null
  RT_USED="$work/library.used" python3 -I tests/tables/beside.py $library $sqlite/tables $sqlite/sqlite3 show 5 300
}

sql_uses() {
  python3 -I tests/sql/texts.py tokens "$work/tokens" uses 20000
  RT_USED="$work/sql.used" build/native/sql-uses tokens "$work/tokens" > /dev/null
  python3 -I tests/sql/texts.py tables "$work/tables" uses 20000
  build/sqlite/arm64/sql columns "$work/tables" "$work/stored" > /dev/null
  RT_USED="$work/library-columns.used" build/library/macos/codec-uses columns "$work/stored" > /dev/null
}

parts=(same_text same_ends planted codec_uses tables_uses sql_uses) running=() failed=0
for part in "${parts[@]}"; do $part > "$work/$part.report" 2>&1 & running+=($!); done
for i in "${!parts[@]}"; do
  wait "${running[i]}" || { failed=1; echo "FAILED: ${parts[i]}"; }
  cat "$work/${parts[i]}.report"
done

# ---- Nothing untested is in use.

sed -n 's/^+ //p' "$work"/*.used | sort -u > "$work/ran"
for name in codec tables sql "$@" library; do
  marked=build/native/$name-uses.c
  [ $name != library ] || marked=build/library/sqlite4-uses.c
  sed -n 's/^  "\(.*\)",$/\1/p' "$marked" | sort -u > "$work/uses"
  [ -s "$work/uses" ] || fail "$marked names no construct"
  # A proof rules out that `unreachable` runs.
  comm -23 "$work/uses" "$work/ran" | grep -vx unreachable > "$work/untested" || true
  if [ -s "$work/untested" ]; then
    fail "$name uses what no test has run:"; sed 's/^/  /' "$work/untested"
  else
    echo "$name uses $(wc -l < "$work/uses" | tr -d ' ') constructs, and compared tests have run each of them"
  fi
done
exit $failed
