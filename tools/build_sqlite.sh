#!/bin/bash
# build_sqlite.sh OUTPUT_FOLDER. Builds the real SQLite 3.55.0 that every phase is compared with:
# its shell, its benchmark, the sqllogictest runner, and its side of tests/codec, tests/tables and tests/sql.
# If none of our files has changed since the last time, there is nothing to do.
#
# The options are SQLite's own advice for a program with one thread: no mutexes and no memory
# statistics. That makes it faster than the default build, so our speed gates are not flattered.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$1
amalgamation=build/downloads/amalgamation/sqlite-amalgamation-3550000
tests=build/downloads/src/sqlite-src-3550000/test
slt=build/downloads/sqllogictest/src
flags=(-O2 -DSQLITE_THREADSAFE=0 -DSQLITE_DEFAULT_MEMSTATUS=0)
libs=()
[ "$(uname)" = Darwin ] || libs=(-lm)
if [ -e "$out/begin" ] &&
  [ -z "$(find tests/codec tests/tables tests/sql tools/build_sqlite.sh -name '*.[ch]' -newer "$out/begin" -o -name build_sqlite.sh -newer "$out/begin")" ]
then exit; fi
mkdir -p "$out"
touch "$out/begin.new"  # Files that change while it builds are newer than this.
${CC:-cc} "${flags[@]}" -I$amalgamation tests/codec/sqlite.c -o "$out/codec" ${libs[@]+"${libs[@]}"} &
d=$!
${CC:-cc} "${flags[@]}" -I$amalgamation tests/tables/sqlite.c -o "$out/tables" ${libs[@]+"${libs[@]}"} &
e=$!
${CC:-cc} "${flags[@]}" -I$amalgamation tests/sql/sqlite.c -o "$out/sql" ${libs[@]+"${libs[@]}"} &
f=$!
${CC:-cc} "${flags[@]}" -c $amalgamation/sqlite3.c -o "$out/sqlite3.o"
${CC:-cc} "${flags[@]}" -I$amalgamation $amalgamation/shell.c "$out/sqlite3.o" -o "$out/sqlite3" ${libs[@]+"${libs[@]}"} &
a=$!
${CC:-cc} "${flags[@]}" -I$amalgamation $tests/speedtest1.c "$out/sqlite3.o" -o "$out/speedtest1" ${libs[@]+"${libs[@]}"} &
b=$!
${CC:-cc} "${flags[@]}" -DOMIT_ODBC=1 -I$amalgamation -I$slt $slt/sqllogictest.c $slt/md5.c "$out/sqlite3.o" -o "$out/sqllogictest" ${libs[@]+"${libs[@]}"} &
c=$!
wait $a; wait $b; wait $c; wait $d; wait $e; wait $f
"$out/sqlite3" --version
mv "$out/begin.new" "$out/begin"
