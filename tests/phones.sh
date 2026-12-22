#!/bin/bash
# tests/phones.sh [PLATFORM...]: compares the C library with SQLite on phones. First run: tools/native.sh language calls
#
#   ios                   the iOS simulator, or $SIMULATOR
#   android               the Android emulator, or the phone $ANDROID_SERIAL
#   android-x86_64        the library for x86-64 Android, in the x86-64 Linux container
#   android-x86           the one for 32-bit x86, there as well
#   android-armeabi-v7a   the one for 32-bit ARM, there as well
#   translator            not the library, but the test of tools/translate as Android's code for these three
#
# On the first two the app runs as well, which calls the library from Swift or Kotlin. $COUNT is the number of lines for
# each command of tests/codec. Without arguments it runs all. The library for the x64 iOS simulator needs an Intel
# Mac, or a simulator that still runs Intel's code.
set -euo pipefail
cd "$(dirname "$0")/.."
adb=${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools/adb
count=${COUNT:-500000}
[ $# -gt 0 ] || set -- ios android android-x86_64 android-x86 android-armeabi-v7a translator
work=build/phones
rm -rf $work
mkdir -p $work/files
export FILES=$PWD/$work/files

# Builds the libraries and apps while the devices start. A build that fails leaves no old one behind.
apps=() devices=()
for platform in "$@"; do
  case $platform in
    ios|android) apps+=($platform); tests/devices.sh $platform > $work/$platform.id & devices+=($!) ;;
    android-x86_64|android-x86|android-armeabi-v7a|translator) ;;
    *) sed -n 's/^# \{0,1\}//p' "$0"; exit 2 ;;
  esac
done
rm -rf build/library/{android,ios} build/apps/android/app/outputs build/apps/ios/Build/Products
tools/library.sh android ios
[ ${#apps[@]} = 0 ] || apps/build.sh "${apps[@]}"
for process in ${devices[@]+"${devices[@]}"}; do wait "$process"; done

# wait_for_total COMMAND...: prints the lines of the app's report, which COMMAND shows so far.
wait_for_total() {
  local i
  for ((i = 0; i < 20; i++)); do
    "$@" > $work/$platform.report 2> /dev/null || true
    ! grep -q '^TOTAL' $work/$platform.report || break
    sleep 1
  done
  grep -E 'lines, [0-9]+ differ' $work/$platform.report | sed 's/^/  /'
  grep -qE '^TOTAL [1-9][0-9]* lines, 0 differ' $work/$platform.report
}

android() {
  export ANDROID_SERIAL=$(cat $work/$platform.id)
  echo "$("$adb" shell 'echo "$(getprop ro.product.model), Android $(getprop ro.build.version.release), $(getprop ro.product.cpu.abi), pages of $(getconf PAGE_SIZE) bytes"')"
  "$adb" push build/library/android/arm64-v8a/codec /data/local/tmp/sqlite4-codec > /dev/null 2>&1
  "$adb" shell "rm -rf /data/local/tmp/sqlite4-files && mkdir /data/local/tmp/sqlite4-files"
  PUSH=tests/calls/on/push tests/calls/run.sh tests/calls/on/android "$count" || return 1
  "$adb" shell rm -rf /data/local/tmp/sqlite4-files
  echo "the Kotlin app:"
  "$adb" install -r build/apps/android/app/outputs/apk/debug/app-debug.apk > /dev/null 2>&1
  local since
  since=$("$adb" shell date +%s.000)
  "$adb" shell am start -S -W -n sqlite4.check/.MainActivity > /dev/null
  said() { "$adb" logcat -d -v raw -T "$since" -s sqlite4:I | tr -d '\r'; }
  wait_for_total said
}

ios() {
  export SIMULATOR=$(cat $work/$platform.id)
  echo "$(xcrun simctl list devices | sed -n "s/^ *\(.*\) ($SIMULATOR).*/\1/p"), $(xcrun simctl list devices | awk -v id="$SIMULATOR" '/^--/ { name = $2 " " $3 } index($0, id) { print name }')"
  tests/calls/run.sh tests/calls/on/ios "$count" || return 1
  echo "the Swift app:"
  xcrun simctl bootstatus "$SIMULATOR" -b > /dev/null
  xcrun simctl install "$SIMULATOR" build/apps/ios/Build/Products/Release-iphonesimulator/Check.app
  local console status=0
  xcrun simctl launch --terminate-running-process --console-pty "$SIMULATOR" sqlite4.check < /dev/null > $work/ios.app 2>&1 & console=$!
  console_so_far() { tr -d '\r' < $work/ios.app; }
  wait_for_total console_so_far || status=1
  kill $console 2> /dev/null || true
  return $status
}

# Android's code on Linux, for processors that no emulator here has
on_linux() {
  echo "$1 on $(docker exec sqlite4 uname -srm), a program without a dynamic linker"
  ABI=$1 PER_RUN=2000 tests/calls/run.sh tests/calls/on/linux "$count"
}
android-x86_64() { on_linux x86_64; }
android-x86() { on_linux x86; }
android-armeabi-v7a() { THREADS=${THREADS:-300} on_linux armeabi-v7a; }
translator() { tests/language/android.sh; }

# The platforms run at the same time.
source tests/parts.sh
export JOBS=3
for platform in "$@"; do part $platform $platform; done
report
