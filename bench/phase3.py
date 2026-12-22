"""Phase 3: reading whole tables of a database file, against SQLite built with clang -O2.

python3 bench/phase3.py mac|android|x86_64 [OUR_PROGRAM]. On x86_64 it is the official build in the container, whose path
has to be given. Each run opens the file anew. The first table reads whole records, on SQLite's side with the functions
of its B-tree. The second reads all values, through our C library and with SQLite's `sqlite3_step` and
`sqlite3_column_..`. The last one shows what the library doesn't do yet: SQLite never reads what stands behind the last
column that it needs, and ours does.
First run: tools/native.sh tables calls, then tools/library.sh macos android
"""
import os
import random
import sqlite3
import sys
from pathlib import Path

from android import THERE, prepare
from harness import Workload, compare

DATABASE = Path("build/bench/phase3/tables.db")
# How often a run reads a table's records, and its values
TIMES = {"person": (6, 12), "entry": (12, 12), "number": (8, 12), "photo": (30, 40)}


def make():
    """50 MB: people, texts of a few hundred bytes, small integers, and blobs that fill 3 to 15 pages."""
    rng = random.Random(3)

    def word(low, high):
        return "".join(rng.choices("abcdefghijklmnopqrstuvwxyz", k=rng.randrange(low, high)))

    DATABASE.parent.mkdir(parents=True, exist_ok=True)
    unfinished = DATABASE.with_suffix(".new")
    unfinished.unlink(missing_ok=True)
    with sqlite3.connect(unfinished) as db:
        db.execute("PRAGMA page_size = 4096")
        db.execute("PRAGMA journal_mode = off")
        db.execute("CREATE TABLE person(id INTEGER PRIMARY KEY, name TEXT, email TEXT, age INT, height REAL, joined INT)")
        db.executemany("INSERT INTO person VALUES (?, ?, ?, ?, ?, ?)", (
            (i, word(8, 20), word(10, 30) + "@example.com", rng.randrange(100), rng.random() * 2, 1_600_000_000 + rng.randrange(10**8))
            for i in range(1, 200_001)))
        db.execute("CREATE TABLE entry(id INTEGER PRIMARY KEY, title TEXT, body TEXT, stars INT)")
        db.executemany("INSERT INTO entry VALUES (?, ?, ?, ?)", (
            (i, word(10, 40), word(200, 900), rng.randrange(5)) for i in range(1, 30_001)))
        db.execute("CREATE TABLE number(id INTEGER PRIMARY KEY, a INT, b INT, c INT)")
        db.executemany("INSERT INTO number VALUES (?, ?, ?, ?)", (
            (i, rng.randrange(100), rng.randrange(10**6), rng.randrange(10**12)) for i in range(1, 300_001)))
        db.execute("CREATE TABLE photo(id INTEGER PRIMARY KEY, name TEXT, bytes BLOB)")
        db.executemany("INSERT INTO photo VALUES (?, ?, ?)", (
            (i, word(5, 20), rng.randbytes(rng.randrange(10_000, 60_000))) for i in range(1, 301)))
    db.close()
    unfinished.rename(DATABASE)


def tables():
    """The name, the root and the number of columns of each table."""
    db = sqlite3.connect(f"file:{DATABASE}?mode=ro", uri=True)
    for name, root in db.execute("SELECT name, rootpage FROM sqlite_schema WHERE type = 'table'").fetchall():
        yield name, root, len(db.execute(f"PRAGMA table_info({name})").fetchall())
    db.close()


def main():
    where = sys.argv[1]
    runs, scale = int(os.environ.get("RUNS", "9")), float(os.environ.get("SCALE", "1"))
    if not DATABASE.exists():
        make()
    file, options = DATABASE, {}
    if where == "android":
        sqlite, programs, options = prepare("tables", [DATABASE])
        file = f"{THERE}/{DATABASE.name}"
    elif where == "x86_64":
        sqlite, programs = "build/sqlite/x86_64/tables", [sys.argv[2]]
    else:
        sqlite, programs = "build/sqlite/arm64/tables", ["build/native/tables", "build/library/macos/codec"]

    def times(name, column):
        return str(max(1, int(TIMES[name][column] * scale)))

    def work(name, program, *words):
        return Workload(name, [program, *words], [sqlite, *words])

    known = list(tables())
    print(f"\n### Whole records, {where}\n")
    met = compare([work(name, programs[0], "time", str(file), str(root), times(name, 0)) for name, root, _ in known], runs, gate=2, **options)
    if len(programs) == 2:
        def values(name, root, columns):
            return work(name, programs[1], "time-values", str(file), str(root), times(name, 1), str(columns))

        print(f"\n### All values, through the C library, {where}\n")
        met &= compare([values(*table) for table in known], runs, gate=2, **options)
        print(f"\n### Without the last column, which has the blobs, {where} (no gate)\n")
        compare([values(name, root, columns - 1) for name, root, columns in known if name == "photo"], runs, **options)
    return met


if __name__ == "__main__":
    sys.exit(not main())
