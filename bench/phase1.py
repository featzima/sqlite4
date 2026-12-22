"""Phase 1: reading and writing variable-length integers and rows, against SQLite's own functions.

Both programs do the same work on the same lines, many times over. tests/codec/sqlite.c says which of SQLite's
functions run. Rows are read against the faster of its two ways, which lends text instead of copying it.
"""
import os
import random
import sys

sys.path.insert(0, "tests/codec")
from cases import encode_row, encode_varint, print_row  # noqa: E402
from harness import Workload, compare  # noqa: E402

FOLDER = "build/bench/phase1"
RUNS = int(os.environ.get("RUNS", "9"))
rng = random.Random("phase 1")


def text(low, high):
    return bytes(rng.choices(b"abcdefghijklmnopqrstuvwxyz ", k=rng.randint(low, high)))


def person(key):
    """A typical row: two numbers, a name, a price, a longer text, a flag and a NULL."""
    return [("i", key), ("t", text(5, 20)), ("i", rng.randrange(100_000)), ("r", rng.getrandbits(62)),
            ("t", text(20, 60)), ("i", rng.randrange(2)), ("n", None)]


def entry(_):
    """An index entry: a number and a rowid."""
    return [("i", rng.randrange(1_000_000)), ("i", rng.randrange(100_000))]


def numbers(_):
    """Twenty numbers of every size."""
    return [("i", rng.getrandbits(rng.choice([1, 6, 14, 22, 30, 46, 62])) * rng.choice([1, -1])) for _ in range(20)]


def save(name, lines):
    os.makedirs(FOLDER, exist_ok=True)
    path = f"{FOLDER}/{name}.txt"
    with open(path, "w") as file:
        file.writelines(f"{line}\n" for line in lines)
    return path


def workloads(ours, sqlite, scale=1.0):
    def work(name, command, theirs, times, lines):
        times = str(max(1, int(times * scale)))
        return Workload(name, [ours, command, times], [sqlite, theirs, times], save(name.replace(" ", "-"), lines))

    small = [rng.getrandbits(rng.choice([7, 7, 7, 14])) for _ in range(2000)]
    mixed = [rng.getrandbits(rng.randint(1, 64)) for _ in range(2000)]
    yield work("read small integers", "time-read-varints", "time-read-varints", 60_000, [encode_varint(v).hex() for v in small])
    yield work("read all sizes", "time-read-varints", "time-read-varints", 25_000, [encode_varint(v).hex() for v in mixed])
    yield work("write small integers", "time-write-varints", "time-write-varints", 60_000, small)
    yield work("write all sizes", "time-write-varints", "time-write-varints", 25_000, mixed)
    for kind, count, times in (person, 1000, 5_000), (entry, 1000, 15_000), (numbers, 300, 8_000):
        rows = [kind(key) for key in range(count)]
        records = [f"{len(row)} {encode_row(row).hex()}" for row in rows]
        yield work(f"read rows {kind.__name__}", "time-read-rows", "time-unpack-rows", times, records)
        yield work(f"write rows {kind.__name__}", "time-write-rows", "time-write-rows", times, [print_row(row) for row in rows])


if __name__ == "__main__":
    ours, sqlite = sys.argv[1:3]
    sys.exit(not compare(list(workloads(ours, sqlite, float(os.environ.get("SCALE", "1")))), RUNS, gate=1.5))
