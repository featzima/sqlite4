"""Builds programs with the NDK and times them on the Android emulator, or on the phone $ANDROID_SERIAL."""
import os
import subprocess
from pathlib import Path

SDK = Path(os.environ.get("ANDROID_HOME", Path.home() / "Library/Android/sdk"))
CLANG = Path(os.environ.get("ANDROID_NDK", SDK / "ndk/28.2.13676358")) / "toolchains/llvm/prebuilt/darwin-x86_64/bin/clang"
AMALGAMATION = "build/downloads/amalgamation/sqlite-amalgamation-3550000"
THERE = "/data/local/tmp/sqlite4-bench"


def prepare(name, files):
    """Builds both sides of tests/NAME, and puts them and the files on the device. Returns the paths there of SQLite's
    side, our program and our library's, and what `compare` needs to time them."""
    to = Path("build/bench/android")
    to.mkdir(parents=True, exist_ok=True)
    target = "--target=aarch64-linux-android24"
    sqlite = ["-O2", "-DSQLITE_THREADSAFE=0", "-DSQLITE_DEFAULT_MEMSTATUS=0", f"-I{AMALGAMATION}", f"tests/{name}/sqlite.c", "-lm"]
    builds = [[CLANG, target, *sqlite, "-o", to / "sqlite"],
              ["tools/translate/cc.sh", "fast", target, "-llog", f"build/native/{name}.c", "-o", to / "program"],
              [CLANG, target, "-O2", "bench/timed.c", "-o", to / "timed"]]
    for build in [subprocess.Popen(words, env=os.environ | {"CC": str(CLANG)}) for words in builds]:
        if build.wait():
            raise SystemExit("a build for Android fails")
    device = subprocess.run(["tests/devices.sh", "android"], stdout=subprocess.PIPE, text=True, check=True).stdout.strip()
    adb = [SDK / "platform-tools/adb", "-s", device]
    programs = [to / "sqlite", to / "program", to / "timed"]
    subprocess.run([*adb, "shell", "mkdir", "-p", THERE], check=True)
    subprocess.run([*adb, "push", "build/library/android/arm64-v8a/codec", f"{THERE}/library"], check=True, stdout=subprocess.DEVNULL)
    subprocess.run([*adb, "push", *programs, *files, THERE], check=True, stdout=subprocess.DEVNULL)

    def run(command, stdin):
        stdin = stdin if stdin == os.devnull else f"{THERE}/{Path(stdin).name}"
        seconds = int(subprocess.run([*adb, "shell", f"{THERE}/timed", stdin, *command], stdout=subprocess.PIPE, check=True).stdout) / 1e6
        return seconds, seconds

    return f"{THERE}/sqlite", [f"{THERE}/program", f"{THERE}/library"], {"run": run}
