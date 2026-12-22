"""Phase 2: the workloads of phase 1 on arm64, as on phones, against SQLite built with clang -O2.

python3 bench/phase2.py mac|android. The first table is about our own program, and the second about the C library, called
as an app calls it. SQLite's side doesn't go through its public functions, so it saves what those calls cost.
First run: tools/native.sh codec calls, then tools/library.sh macos android
"""
import os
import subprocess
import sys
from pathlib import Path

from harness import compare
from phase1 import FOLDER, workloads

SDK = Path(os.environ.get("ANDROID_HOME", Path.home() / "Library/Android/sdk"))
CLANG = Path(os.environ.get("ANDROID_NDK", SDK / "ndk/28.2.13676358")) / "toolchains/llvm/prebuilt/darwin-x86_64/bin/clang"
AMALGAMATION = "build/downloads/amalgamation/sqlite-amalgamation-3550000"
THERE = "/data/local/tmp/sqlite4-bench"
TITLES = ["The program", "The C library"]


def mac():
    return "build/sqlite/arm64/codec", ["build/native/codec", "build/library/macos/codec"], {}


def android():
    """Builds both sides with the NDK, puts them on the device, and gives a way to time them there."""
    to = Path("build/bench/android")
    to.mkdir(parents=True, exist_ok=True)
    target = "--target=aarch64-linux-android24"
    sqlite = ["-O2", "-DSQLITE_THREADSAFE=0", "-DSQLITE_DEFAULT_MEMSTATUS=0", f"-I{AMALGAMATION}", "tests/codec/sqlite.c", "-lm"]
    builds = [[CLANG, target, *sqlite, "-o", to / "sqlite"],
              ["tools/translate/cc.sh", "fast", target, "-llog", "build/native/codec.c", "-o", to / "program"],
              [CLANG, target, "-O2", "bench/timed.c", "-o", to / "timed"]]
    for build in [subprocess.Popen(words, env=os.environ | {"CC": str(CLANG)}) for words in builds]:
        if build.wait():
            raise SystemExit("a build for Android fails")
    device = subprocess.run(["tests/devices.sh", "android"], stdout=subprocess.PIPE, text=True, check=True).stdout.strip()
    adb = [SDK / "platform-tools/adb", "-s", device]
    files = [*(to / name for name in ("sqlite", "program", "timed")), *Path(FOLDER).glob("*.txt")]
    subprocess.run([*adb, "shell", "mkdir", "-p", THERE], check=True)
    subprocess.run([*adb, "push", "build/library/android/arm64-v8a/codec", f"{THERE}/library"], check=True, stdout=subprocess.DEVNULL)
    subprocess.run([*adb, "push", *files, THERE], check=True, stdout=subprocess.DEVNULL)

    def run(command, stdin):
        words = [f"{THERE}/timed", f"{THERE}/{Path(stdin).name}", *command]
        seconds = int(subprocess.run([*adb, "shell", *words], stdout=subprocess.PIPE, check=True).stdout) / 1e6
        return seconds, seconds

    return f"{THERE}/sqlite", [f"{THERE}/program", f"{THERE}/library"], {"run": run}


def main():
    where = sys.argv[1]
    runs, scale = int(os.environ.get("RUNS", "7")), float(os.environ.get("SCALE", "1"))
    list(workloads("", "", scale))  # This writes the files that the device needs.
    sqlite, programs, options = {"mac": mac, "android": android}[where]()
    met = True
    for title, ours in zip(TITLES, programs):
        print(f"\n### {title}, {where}\n")
        met &= compare(list(workloads(ours, sqlite, scale)), runs, gate=2, **options)
    return met


if __name__ == "__main__":
    sys.exit(not main())
