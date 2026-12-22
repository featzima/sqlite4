#!/bin/bash
# tools/fetch_rattle.sh. Gets Rattle's source at the pinned commit, and a prebuilt compiler.
#
# Building the compiler takes hours and 32 GB of memory. That build is reproducible, and six people
# who did it independently got this very file (github.com/anthropics/rattle/issues/13), so the
# download is accepted only if its hash is theirs.
set -euo pipefail
cd "$(dirname "$0")/.."
commit=3237c1496bb7566637d2bacf51c67d8c984d4e56
compiler=f33002fbf311d44a0c1d4df229dbcbed5bdb06e401a992fb12f615fdc35747e0
archive=https://github.com/mikamika06/rattleup/releases/download/rattle-3237c1496/rattle-x86_64-linux.tar.zst

if ! git -C build/rattle cat-file -e $commit 2> /dev/null; then
  git init -q build/rattle
  git -C build/rattle fetch -q --depth 1 https://github.com/anthropics/rattle.git $commit
  git -C build/rattle checkout -q --detach $commit
fi
if [ "$(git -C build/rattle rev-parse HEAD)" != $commit ] || [ -n "$(git -C build/rattle status --porcelain)" ]; then
  echo "build/rattle is not a clean checkout of $commit" >&2
  exit 1
fi

# This is where Rattle's own bootstrap leaves the compiler, and where its Bazel rules look for it.
built=build/rattle/rattle/build/rattle
if [ ! -f $built ]; then
  mkdir -p "$(dirname $built)"
  curl -fsSL "$archive" | tar --zstd -xOf - rattle-x86_64-linux/bin/rattle > $built.part
  chmod +x $built.part
  mv $built.part $built
fi
echo "$compiler  $built" | shasum -a 256 -c - > /dev/null || { echo "the compiler has the wrong hash" >&2; exit 1; }
