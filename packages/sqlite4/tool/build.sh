#!/bin/bash
# tool/build.sh [android] [ios]: makes the libraries that this package has ready for phones, from native/sqlite4.c.
# Without arguments it makes those of both systems.
#
# android needs the NDK, in $ANDROID_NDK_HOME or in the SDK of this computer. ios needs a Mac with Xcode.
set -euo pipefail
cd "$(dirname "$0")/../native"
[ $# -gt 0 ] || set -- android ios

# hook/build.dart has the same flags. A frame that is smaller than any system's guard page can't jump over it, so a full
# stack always ends the program.
flags=(-std=gnu17 -O3 -mllvm -inline-threshold=400 -fno-strict-aliasing -fno-strict-overflow -ffp-contract=off
  -Wframe-larger-than=4000 -Werror -fvisibility=hidden -fPIC -shared)

# all_end PROCESS...: waits for them, and fails if one of them did.
all_end() {
  local process failed=0
  for process in "$@"; do wait "$process" || failed=1; done
  return $failed
}

android() {
  local ndk=${ANDROID_NDK_HOME:-} bin name target processes=()
  [ -n "$ndk" ] || ndk=$(printf '%s\n' "${ANDROID_HOME:-$HOME/Library/Android/sdk}"/ndk/* | sort -V | tail -n 1)
  bin=$(echo "$ndk"/toolchains/llvm/prebuilt/*/bin)
  rm -rf android
  while read -r name target; do
    mkdir -p "android/$name"
    # Phones may have pages of 4 or 16 KiB. The library has to stay loaded, as threads run its code when they end.
    "$bin/clang" "--target=${target}24" "${flags[@]}" sqlite4.c -o "android/$name/libsqlite4.so" -llog -Wl,-soname,libsqlite4.so \
      -Wl,--no-undefined -Wl,-z,max-page-size=16384 -Wl,-z,nodelete -Wl,--gc-sections -Wl,--strip-all &
    processes+=($!)
  done << 'END'
arm armv7a-linux-androideabi
arm64 aarch64-linux-android
ia32 i686-linux-android
x64 x86_64-linux-android
END
  all_end "${processes[@]}"
}

# one_for_ios FOLDER SDK TARGET
one_for_ios() {
  mkdir -p "$1"
  xcrun --sdk "$2" clang "--target=$3" -isysroot "$(xcrun --sdk "$2" --show-sdk-path)" "${flags[@]}" sqlite4.c -o "$1/libsqlite4.dylib" \
    -install_name @rpath/libsqlite4.dylib -Wl,-headerpad_max_install_names -Wl,-dead_strip -Wl,-x
}

ios() {
  local processes=()
  rm -rf ios ios_simulator
  one_for_ios ios/arm64 iphoneos arm64-apple-ios13.0 & processes+=($!)
  one_for_ios ios_simulator/arm64 iphonesimulator arm64-apple-ios14.0-simulator & processes+=($!)
  one_for_ios ios_simulator/x64 iphonesimulator x86_64-apple-ios13.0-simulator & processes+=($!)
  all_end "${processes[@]}"
}

for system in "$@"; do
  case $system in
    android) android ;;
    ios) ios ;;
    *) echo "tool/build.sh android|ios..." >&2; exit 2 ;;
  esac
done
find . -name 'libsqlite4.*' -exec ls -l {} + | awk '{ sub(/^\./, "native", $NF); print $5 " bytes: " $NF }'
