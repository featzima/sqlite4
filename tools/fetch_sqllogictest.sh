#!/bin/bash
# fetch_sqllogictest.sh [PATH...]. Downloads parts of the pinned sqllogictest repository.
# Without arguments: the test runner and select1 to select5. Later phases add test/random
# and test/index, about 1 GB. Git checks every file against the pinned commit.
set -euo pipefail
cd "$(dirname "$0")/.."
commit=c93ac416f05635ff5cc490009add936d9753d01d
repo=build/downloads/sqllogictest
[ $# -gt 0 ] || set -- src/sqllogictest.c src/sqllogictest.h src/slt_sqlite.c src/slt_odbc3.c src/md5.c \
  test/select1.test test/select2.test test/select3.test test/select4.test test/select5.test

is_complete() {
  [ "$(git -C $repo rev-parse HEAD 2> /dev/null)" = $commit ] || return 1
  local path
  for path in "$@"; do [ -e "$repo/$path" ] || return 1; done
}
if is_complete "$@"; then exit 0; fi

if [ ! -d $repo/.git ]; then
  git init -q $repo
  git -C $repo remote add origin https://github.com/gregrahn/sqllogictest.git
  git -C $repo config remote.origin.promisor true
  git -C $repo config remote.origin.partialclonefilter blob:none
  git -C $repo sparse-checkout set --no-cone "/$1"
fi
git -C $repo cat-file -e $commit 2> /dev/null || git -C $repo fetch -q --depth 1 --filter=blob:none origin $commit
git -C $repo sparse-checkout add "${@/#//}"
git -C $repo checkout -q --detach $commit
is_complete "$@" || { echo "some sqllogictest files are missing: $*" >&2; exit 1; }
