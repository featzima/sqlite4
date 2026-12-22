#!/bin/bash
# tools/native.sh NAME...: builds the programs of tests/NAME for this Mac, from the code that their proofs are about.
#
# tools/mir.sh gets the MIR that the verdict of each program covers. tools/translate turns it into C, which clang compiles
# three times: NAME is fast, NAME-checked stops at anything that a proof rules out, and NAME-uses writes
# down what it runs of the language. All of it goes to build/native.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/native
# An old build must not outlive a failure.
for name in "$@"; do rm -rf "build/native/$name"{,-checked,-uses}{,.c,.dSYM}; done
tools/mir.sh "$@"

running=()
for name in "$@"; do
  to=build/native/$name
  { echo "$name: $(python3 tools/translate/to_c.py "build/mir/$name.mir" "$to.c")"
    tools/translate/cc.sh fast -o "$to" "$to.c" & fast=$!
    tools/translate/cc.sh checked -o "$to-checked" "$to.c" & checked=$!
    python3 tools/translate/to_c.py "build/mir/$name.mir" "$to-uses.c" --uses > /dev/null
    tools/translate/cc.sh fast -O1 -o "$to-uses" "$to-uses.c"
    wait $fast; wait $checked; } & running+=($!)
done
failed=0
for process in "${running[@]}"; do wait "$process" || failed=1; done
exit $failed
