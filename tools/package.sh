#!/bin/bash
# tools/package.sh [--check]: puts the C code of the library into the Dart package, or checks that the package has it.
#
# The code comes from what the proof of tests/calls is about. First run: tools/native.sh calls
set -euo pipefail
cd "$(dirname "$0")/.."
tools/library.sh > /dev/null
failed=0
for file in build/library/sqlite4.c tools/translate/runtime.h crates/capi/sqlite4.h; do
  copy=packages/sqlite4/native/${file##*/}
  if [ "${1:-}" != --check ]; then
    cp "$file" "$copy"
  elif ! cmp "$file" "$copy"; then
    failed=1
  fi
done
exit $failed
