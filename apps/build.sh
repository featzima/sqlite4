#!/bin/bash
# apps/build.sh PLATFORM...: builds the apps that check the library from Kotlin (android) and Swift (ios).
# First run: tools/library.sh PLATFORM...
#
# Each app brings cases of tests/codec along: build/apps/cases/NAME.in, and in NAME.out what SQLite 3.55.0 answers.
set -euo pipefail
cd "$(dirname "$0")/.."
cases=build/apps/cases
mkdir -p $cases
making=()
for kind in read-varints write-varints read-rows write-rows; do
  { python3 tests/codec/cases.py $kind apps 2000 > $cases/$kind.in
    build/sqlite/arm64/codec $kind < $cases/$kind.in > $cases/$kind.out; } & making+=($!)
done
for process in "${making[@]}"; do wait "$process"; done

# Gradle takes everything from its cache. To let it download what is missing: OFFLINE= apps/build.sh android
android() {
  JAVA_HOME=${JAVA_HOME:-$(/usr/libexec/java_home -v 21)} ANDROID_HOME=${ANDROID_HOME:-$HOME/Library/Android/sdk} \
    gradle --project-dir apps/android ${OFFLINE---offline} --console=plain --quiet :app:assembleDebug
}
ios() {
  xcodebuild -quiet -project apps/ios/Check.xcodeproj -scheme Check -configuration Release -sdk iphonesimulator \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath build/apps/ios ARCHS=arm64 build
}
running=() failed=0
for platform in "$@"; do $platform > build/apps/$platform.log 2>&1 & running+=($!); done
for process in "${running[@]}"; do wait "$process" || failed=1; done
[ $failed = 0 ] || for platform in "$@"; do tail -30 build/apps/$platform.log; done
exit $failed
