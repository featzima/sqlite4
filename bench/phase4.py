"""Phase 4: looking rows up by their rowids and by indexes, against SQLite's prepared statements, built with clang -O2.

python3 bench/phase4.py mac|android|x86_64 [OUR_PROGRAM]. On x86_64 it is the official build in the container, whose path
has to be given. A run opens the file once, and then looks up all keys as many times as TIMES says. That is a million random
lookups for a rowid. Each side reads all values of the rows that it finds.
First run: tools/native.sh tables calls, then tools/library.sh macos android
"""
import os
import random
import sqlite3
import struct
import sys
from pathlib import Path

from android import THERE, prepare
from harness import Workload, compare

FOLDER = Path("build/bench/phase4")
KEYS = 100_000
# What a workload finds its rows by, how often a run looks up all keys, and what it is about
WORK = {
    "rowid": (10, "a rowid"),
    "missing": (10, "a rowid that isn't there"),
    "number": (3, "an integer"),
    "name": (3, "a text"),
    "city": (1, "a value of 80 rows"),
    "pair": (3, "two values, the second descending"),
    "word": (3, "a text, in a table WITHOUT ROWID"),
}


def make(file, people):
    """People with five indexes' worth of columns, and words in a table WITHOUT ROWID."""
    rng = random.Random(4)

    def word(low, high):
        return "".join(rng.choices("abcdefghijklmnopqrstuvwxyz", k=rng.randrange(low, high)))

    unfinished = file.with_suffix(".new")
    unfinished.unlink(missing_ok=True)
    with sqlite3.connect(unfinished) as db:
        db.execute("PRAGMA page_size = 4096")
        db.execute("PRAGMA journal_mode = off")
        db.execute("CREATE TABLE person(id INTEGER PRIMARY KEY, name TEXT, email TEXT, age INT, height REAL, joined INT, city INT)")
        # Every other rowid stays free.
        db.executemany("INSERT INTO person VALUES (?, ?, ?, ?, ?, ?, ?)", (
            (2 * i, word(8, 20), word(10, 30) + "@example.com", rng.randrange(100), rng.random() * 2,
             1_600_000_000 + rng.randrange(10**8), rng.randrange(max(1, people // 80))) for i in range(1, people + 1)))
        db.execute("CREATE INDEX by_name ON person(name)")
        db.execute("CREATE INDEX by_joined ON person(joined)")
        db.execute("CREATE INDEX by_city ON person(city)")
        db.execute("CREATE INDEX by_age ON person(age, height DESC)")
        db.execute("CREATE TABLE word(word TEXT PRIMARY KEY, uses INT, meaning TEXT) WITHOUT ROWID")
        db.executemany("INSERT OR IGNORE INTO word VALUES (?, ?, ?)", (
            (word(5, 15), rng.randrange(1000), word(10, 60)) for _ in range(people // 2)))
    db.close()
    unfinished.rename(file)


def record(*values):
    """A key as the bytes of a row, with the kinds of values that the workloads have."""
    types, body = b"", b""
    for value in values:
        if isinstance(value, str):
            types += bytes([13 + 2 * len(value)])
            body += value.encode()
        else:
            types += bytes([7 if isinstance(value, float) else 6])
            body += struct.pack(">d" if isinstance(value, float) else ">q", value)
    return bytes([len(types) + 1]) + types + body


def make_keys(file):
    """For each workload a file of random lookups. tests/tables/values.h describes them."""
    rng = random.Random(5)
    db = sqlite3.connect(f"file:{file}?mode=ro", uri=True)
    roots = dict(db.execute("SELECT name, rootpage FROM sqlite_schema"))
    people, = db.execute("SELECT count(*) FROM person").fetchone()

    def by_index(index, orders, table, query):
        known = db.execute(query).fetchall()
        for _ in range(KEYS if index != "by_city" else KEYS // 10):
            key = record(*rng.choice(known))
            yield b"e" + struct.pack("<IIB", table, roots[index], len(orders)) + bytes(orders) + struct.pack("<I", len(key)) + key

    person = roots["person"]
    lookups = {
        "rowid": (b"r" + struct.pack("<Iq", person, 2 * rng.randrange(1, people + 1)) for _ in range(KEYS)),
        "missing": (b"r" + struct.pack("<Iq", person, 2 * rng.randrange(1, people + 1) - 1) for _ in range(KEYS)),
        "number": by_index("by_joined", [0], person, "SELECT joined FROM person"),
        "name": by_index("by_name", [0], person, "SELECT name FROM person"),
        "city": by_index("by_city", [0], person, "SELECT DISTINCT city FROM person"),
        "pair": by_index("by_age", [0, 1], person, "SELECT age, height FROM person"),
        "word": by_index("word", [0], 0, "SELECT word FROM word"),
    }
    for name, them in lookups.items():
        keys_of(file, name).write_bytes(b"".join(them))
    db.close()


def keys_of(file, name):
    return file.with_name(f"{file.stem}-{name}.keys")


def main():
    where = sys.argv[1]
    runs, scale = int(os.environ.get("RUNS", "9")), float(os.environ.get("SCALE", "1"))
    FOLDER.mkdir(parents=True, exist_ok=True)
    # The small one fits into the memory that each side keeps pages in, which is 2 MB.
    files = {FOLDER / "small.db": 8_000, FOLDER / "large.db": 400_000}
    for file, people in files.items():
        if not file.exists():
            make(file, people)
        if not keys_of(file, "word").exists():
            make_keys(file)
    options, there = {}, str
    if where == "android":
        sqlite, programs, options = prepare("tables", [*files, *(keys_of(file, name) for file in files for name in WORK)])
        program, there = programs[1], lambda file: f"{THERE}/{file.name}"
    elif where == "x86_64":
        sqlite, program = "build/sqlite/x86_64/tables", sys.argv[2]
    else:
        sqlite, program = "build/sqlite/arm64/tables", "build/library/macos/codec"
    met = True
    for file in files:
        print(f"\n### Lookups in a file of {file.stat().st_size / 1e6:.0f} MB, {where}\n")
        work = []
        for name, (times, title) in WORK.items():
            columns = 3 if name == "word" else 7
            words = ["time-lookups", there(file), there(keys_of(file, name)), str(max(1, round(times * scale))), str(columns)]
            work.append(Workload(title, [program, *words], [sqlite, *words]))
        met &= compare(work, runs, gate=2, **options)
    return met


if __name__ == "__main__":
    sys.exit(not main())
