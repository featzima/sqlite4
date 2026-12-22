#!/bin/bash
# tools/translate/cc.sh FAST|CHECKED ARGUMENT...: runs clang ($CC) with the flags that translated programs need.
#
# The proofs give bytes no types and let every number and address wrap, so clang mustn't assume otherwise. A checked
# build stops wherever the program does what a proof rules out, which a correct translation never does.
set -euo pipefail
kind=$1; shift
flags=(-std=gnu17 -fno-strict-aliasing -fno-strict-overflow -ffp-contract=off -I "$(dirname "$0")"
  -Wall -Wextra -Werror -Wno-unused-function -Wno-unused-variable -Wno-unused-label -Wno-unused-but-set-variable
  -Wno-unused-parameter)

# A frame that is smaller than any system's guard page can't jump over it, so a full stack always ends the program.
[ "$kind" = checked ] || flags+=(-Wframe-larger-than=4000)
case $kind in
  # C returns a struct of over two words through memory, so it pays to inline more than clang would by itself.
  fast) flags+=(-O3 -mllvm -inline-threshold=400) ;;
  checked) flags+=(-O1 -g -DRT_CHECKED -fsanitize=address,undefined -fno-sanitize-recover=all) ;;
  *) echo "the first argument is fast or checked" >&2; exit 2 ;;
esac
exec "${CC:-clang}" "${flags[@]}" "$@"
