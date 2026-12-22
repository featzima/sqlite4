#!/bin/bash
# tests/devices.sh android|ios: prints the id of a device to test on. $ANDROID_SERIAL and $SIMULATOR choose one.
# Otherwise it is a virtual device of this project's own, which is made if there is none, and started for Android.
# tests/devices.sh stop: stops both of the project's own.
set -euo pipefail
cd "$(dirname "$0")/.."
sdk=${ANDROID_HOME:-$HOME/Library/Android/sdk}
adb=$sdk/platform-tools/adb
serial=emulator-5582
image='system-images;android-37.2;google_apis_playstore_ps16k;arm64-v8a'  # Its pages have 16 KiB.
export ANDROID_AVD_HOME=$PWD/build/android/avd

emulator_runs() { [ "$("$adb" -s $serial emu avd name 2> /dev/null | head -1 | tr -d '\r')" = sqlite4 ]; }
simulator() { xcrun simctl list devices available | sed -n 's/^ *sqlite4-tests (\([0-9A-F-]*\)).*/\1/p' | head -1; }

case ${1:-} in
  android)
    [ -z "${ANDROID_SERIAL:-}" ] || { echo "$ANDROID_SERIAL"; exit; }
    if ! emulator_runs; then
      if [ ! -d "$ANDROID_AVD_HOME/sqlite4.avd" ]; then
        mkdir -p "$ANDROID_AVD_HOME"
        echo no | "$sdk/cmdline-tools/latest/bin/avdmanager" --silent create avd --name sqlite4 --package "$image" >&2
      fi
      nohup "$sdk/emulator/emulator" -avd sqlite4 -port ${serial#*-} -no-window -no-audio -no-boot-anim -no-snapshot \
        -no-metrics -gpu swiftshader_indirect < /dev/null > build/android/emulator.log 2>&1 &
      for ((i = 0; i < 120; i++)); do
        [ "$("$adb" -s $serial shell getprop sys.boot_completed 2> /dev/null | tr -d '\r')" != 1 ] || break
        sleep 1
      done
      emulator_runs || { echo "the emulator doesn't start, see build/android/emulator.log" >&2; exit 1; }
    fi
    echo $serial ;;
  ios)
    [ -z "${SIMULATOR:-}" ] || { echo "$SIMULATOR"; exit; }
    id=$(simulator)
    echo "${id:-$(xcrun simctl create sqlite4-tests 'iPhone 17')}" ;;
  stop)
    ! emulator_runs || "$adb" -s $serial emu kill > /dev/null
    id=$(simulator)
    [ -z "$id" ] || xcrun simctl shutdown "$id" 2> /dev/null || true ;;
  *) sed -n 's/^# \{0,1\}//p' "$0"; exit 2 ;;
esac
