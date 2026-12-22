"""Phase 2: the workloads of phase 1 on arm64, as on phones, against SQLite built with clang -O2.

python3 bench/phase2.py mac|android. The first table is about our own program, and the second about the C library, called
as an app calls it. SQLite's side doesn't go through its public functions, so it saves what those calls cost.
First run: tools/native.sh codec calls, then tools/library.sh macos android
"""
import os
import sys
from pathlib import Path

from android import prepare
from harness import compare
from phase1 import FOLDER, workloads

TITLES = ["The program", "The C library"]


def main():
    where = sys.argv[1]
    runs, scale = int(os.environ.get("RUNS", "7")), float(os.environ.get("SCALE", "1"))
    list(workloads("", "", scale))  # This writes the files that the device needs.
    if where == "android":
        sqlite, programs, options = prepare("codec", Path(FOLDER).glob("*.txt"))
    else:
        sqlite, programs, options = "build/sqlite/arm64/codec", ["build/native/codec", "build/library/macos/codec"], {}
    met = True
    for title, ours in zip(TITLES, programs):
        print(f"\n### {title}, {where}\n")
        met &= compare(list(workloads(ours, sqlite, scale)), runs, gate=2, **options)
    return met


if __name__ == "__main__":
    sys.exit(not main())
