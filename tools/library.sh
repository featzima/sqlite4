#!/bin/bash
# tools/library.sh PLATFORM...: builds the C library that apps link, from the code that the proof of tests/calls is
# about. A platform is macos, android or ios. First run: tools/native.sh calls
#
# build/library/sqlite4.c is the library as C, and crates/capi/sqlite4.h its header. Each platform's folder has the
# library in the form that its apps want, and `codec`, the program of tests/calls/codec.c, which tests it there.
set -euo pipefail
cd "$(dirname "$0")/.."
out=build/library
source=$out/sqlite4.c
mkdir -p $out
python3 tools/translate/to_c.py build/mir/calls.mir $source --exports crates/capi/sqlite4.h
python3 tools/translate/to_c.py build/mir/calls.mir $out/sqlite4-uses.c --exports crates/capi/sqlite4.h --uses > /dev/null

# compile FAST|CHECKED OUTPUT FLAG...: the library as an object file, with only its header's functions visible.
compile() { tools/translate/cc.sh "$1" "${@:3}" -I crates/capi -fvisibility=hidden -c -o "$2" $source; }
codec=(-std=gnu17 -O2 -Wall -Wextra -Werror -Wno-sign-compare -Wno-unused-function -Wno-unused-parameter
  -I crates/capi tests/calls/codec.c)

macos() {
  local to=$out/macos
  mkdir -p $to
  { compile fast $to/fast.o; clang "${codec[@]}" $to/fast.o -o $to/codec; } & local a=$!
  { compile checked $to/checked.o
    clang "${codec[@]}" -g -fsanitize=address,undefined -fno-sanitize-recover=all $to/checked.o -o $to/codec-checked; } & local b=$!
  { compile fast $to/race.o -O1 -g -fsanitize=thread -Wno-frame-larger-than
    clang "${codec[@]}" -g -fsanitize=thread $to/race.o -o $to/codec-race; } & local c=$!
  wait $a; wait $b; wait $c
}

# Android 7 is the oldest version. Its thread locals are clang's own, and so they are on later versions.
android() {
  local ndk=${ANDROID_NDK:-$HOME/Library/Android/sdk/ndk/28.2.13676358} abi target to
  local bin=$ndk/toolchains/llvm/prebuilt/darwin-x86_64/bin
  for abi in arm64-v8a x86_64; do
    case $abi in arm64-v8a) target=aarch64-linux-android24 ;; *) target=x86_64-linux-android24 ;; esac
    to=$out/android/$abi
    mkdir -p $to $out/android/jniLibs/$abi
    CC=$bin/clang compile fast $to/fast.o --target=$target -fPIC
    # Phones may have pages of 4 or 16 KiB. The library has to stay loaded, as threads run its code when they end.
    $bin/clang --target=$target -shared -fPIC -O2 -Wall -Wextra -Werror -Wno-unused-parameter -fvisibility=hidden -I crates/capi \
      apps/android/jni.c $to/fast.o -o $out/android/jniLibs/$abi/libsqlite4.so -llog -Wl,-soname,libsqlite4.so -Wl,--no-undefined \
      -Wl,-z,max-page-size=16384 -Wl,-z,nodelete -Wl,--gc-sections -Wl,--strip-all
    $bin/clang --target=$target "${codec[@]}" $to/fast.o -o $to/codec -llog -Wl,-z,max-page-size=16384
    # Without a dynamic linker it runs on any Linux. That is how the x86-64 build gets its test.
    [ $abi = arm64-v8a ] || $bin/clang --target=$target -static -DWITHOUT_LOG "${codec[@]}" $to/fast.o -o $to/codec-static
  done
}

ios() {
  local to=$out/ios sdk target libraries=()
  rm -rf $to
  mkdir -p $to/include
  cp crates/capi/sqlite4.h $to/include
  printf 'module CSqlite4 {\n  header "sqlite4.h"\n  export *\n}\n' > $to/include/module.modulemap
  for sdk in iphoneos iphonesimulator; do
    target=arm64-apple-ios15.0
    [ $sdk = iphoneos ] || target+=-simulator
    mkdir -p $to/$sdk
    compile fast $to/$sdk/fast.o -isysroot "$(xcrun --sdk $sdk --show-sdk-path)" --target=$target
    xcrun libtool -static -o $to/$sdk/libsqlite4.a $to/$sdk/fast.o
    libraries+=(-library $to/$sdk/libsqlite4.a -headers $to/include)
  done
  xcodebuild -create-xcframework "${libraries[@]}" -output $to/Sqlite4.xcframework > /dev/null
  clang -isysroot "$(xcrun --sdk iphonesimulator --show-sdk-path)" --target=arm64-apple-ios15.0-simulator "${codec[@]}" \
    $to/iphonesimulator/fast.o -o $to/codec
}

[ $# -gt 0 ] || { sed -n 's/^# \{0,1\}//p' "$0"; exit 2; }
running=()
for platform in "$@"; do
  case $platform in macos|android|ios) $platform & running+=($!) ;; *) echo "no platform $platform" >&2; exit 2 ;; esac
done
failed=0
for process in "${running[@]}"; do wait "$process" || failed=1; done
exit $failed
