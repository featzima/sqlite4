#!/bin/bash
# tests/language/android.sh: runs this folder's program as Android's code for x86-64, 32-bit x86 and 32-bit ARM, in the
# Linux container, and compares what it prints with the official build. First run: tools/native.sh language
#
# On 32-bit processors the translated code still counts with 64 bits, as the proofs do. Only addresses become shorter, at
# the moment when it uses them.
set -euo pipefail
cd "$(dirname "$0")/../.."
ndk=${ANDROID_NDK:-$HOME/Library/Android/sdk/ndk/28.2.13676358}
work=build/native/android
mkdir -p $work
docker exec --workdir /src sqlite4 bazel-bin/tests/language/language > $work/official < /dev/null
docker exec --workdir /src sqlite4 bazel-bin/tests/language/language threads > $work/official-threads < /dev/null

# try ABI TARGET [FILE...]
try() {
  CC=$(echo "$ndk"/toolchains/llvm/prebuilt/*/bin/clang) tools/translate/cc.sh fast -O1 --target="$2" -static \
    -Wl,--wrap={personality,openat,fstat,readlink,pread64} -o "$work/$1" build/native/language.c tests/calls/emulated.c "${@:3}" -lm
  # Each run gets a new container. tests/calls/on/linux says why.
  local run=(docker run --rm --init --interactive --platform linux/amd64 --network none --volume "$PWD/$work:/work:ro" sqlite4 "/work/$1")
  "${run[@]}" < /dev/null > "$work/$1.text" && cmp "$work/$1.text" $work/official || return 1
  "${run[@]}" threads < /dev/null > "$work/$1.threads" && cmp "$work/$1.threads" $work/official-threads || return 1
  echo "$1: the same $(wc -l < "$work/$1.text" | tr -d ' ') lines as the official build, and the same with threads"
}
failed=0
try x86_64 x86_64-linux-android24 & a=$!
try x86 i686-linux-android24 tests/language/missing.c & b=$!
try armeabi-v7a armv7a-linux-androideabi24 tests/language/missing.c & c=$!
for process in $a $b $c; do wait $process || failed=1; done
exit $failed
