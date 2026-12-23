"""Makes database files to test with.

databases.py fuzz FOLDER PART PARTS: SQLite's own damaged test files, each one only once. They are in its databases
test/fuzzdata*.db. This gives one part of them.
databases.py made FOLDER SEED SIZE SHELL: databases with this page size, which have tables with and without rowids, and
all kinds of indexes. There are twelve damaged copies of each that isn't too large. SHELL is SQLite's sqlite3."""
import hashlib
import random
import sqlite3
import struct
import subprocess
import sys
from pathlib import Path


def fuzz(folder, part, parts):
    """SQLite has eight such databases, and two of them hold others."""
    seen = set()
    for source in sorted(Path("build/downloads/src").glob("sqlite-src-*/test/fuzzdata*.db")):
        db = sqlite3.connect(f"file:{source}?immutable=1", uri=True)
        if not db.execute("SELECT 1 FROM sqlite_schema WHERE type = 'table' AND name = 'db'").fetchone():
            continue
        for number, content in db.execute("SELECT dbid, dbcontent FROM db"):
            key = hashlib.sha256(content).digest()
            if content and key not in seen:
                seen.add(key)
                if len(seen) % parts == part:
                    (folder / f"{source.stem}-{number}.db").write_bytes(content)


def value(rng, longest):
    kind = rng.random()
    if kind < 0.15:
        return None
    if kind < 0.45:
        return rng.choice([0, 1, -1, rng.randrange(-128, 128), rng.randrange(-2**31, 2**31), rng.randrange(-2**63, 2**63)])
    if kind < 0.55:
        return rng.choice([0.0, 1.5, -2.0**70, rng.random()])
    if kind < 0.65:  # Texts that some collations take for equal
        return rng.choice(["key", "KEY", "Key ", "key  ", "kez", "", " ", "key\0a", "KEY\0b", "[", "{", "_"]) + rng.choice(["", "1", "2 "])
    size = rng.choice([0, 1, rng.randrange(20), rng.randrange(200), rng.randrange(longest)])
    return rng.randbytes(size) if kind < 0.75 else "".join(rng.choice("abcdefgh EFGHé漢") for _ in range(size))


def keys(rng, columns):
    """What an index sorts by"""
    chosen = rng.sample(columns, rng.choice([1, 1, 2, min(3, len(columns)), len(columns)]) if len(columns) > 1 else 1)
    return ", ".join(column + rng.choice(["", "", " COLLATE nocase", " COLLATE rtrim"]) + rng.choice(["", "", " DESC"]) for column in chosen)


def whole(shell, path, rng, size, reserved, vacuum):
    path.unlink(missing_ok=True)
    # Only the shell can reserve bytes at the end of each page.
    subprocess.run([shell, path, f".filectrl reserve_bytes {reserved}",
                    f"PRAGMA page_size = {size}; PRAGMA auto_vacuum = {vacuum}; VACUUM;"], check=True, stdout=subprocess.DEVNULL)
    db = sqlite3.connect(path)
    db.execute("PRAGMA journal_mode = off")
    db.execute("PRAGMA synchronous = off")
    for table in range(4):
        columns = [f"c{i}" for i in range(rng.randrange(1, 12))]
        has_rowids = rng.random() < 0.75
        parts = [column + rng.choice(["", "", "", " COLLATE nocase", " COLLATE rtrim"]) for column in columns]
        if not has_rowids:
            parts.append(f"PRIMARY KEY({keys(rng, columns)})")
        elif rng.random() < 0.2:
            parts.append(f"UNIQUE({keys(rng, columns)})")
        db.execute(f"CREATE TABLE t{table}({', '.join(parts)}){'' if has_rowids else ' WITHOUT ROWID'}")
        for index in range(rng.choice([0, 1, 1, 2, 3])):
            db.execute(f"CREATE INDEX i{table}_{index} ON t{table}({keys(rng, columns)})")
        longest = rng.choice([30, 300, size * 3])
        rows = rng.choice([0, 1, 30, 100 if longest > 300 else 400 if size < 8192 else 1500])
        many = [[rng.choice([None, rng.randrange(-2**63, 2**63), rng.randrange(1, 10**6)])] + [value(rng, longest) for _ in columns]
                for _ in range(rows)]
        if not has_rowids:
            many = [row[1:] for row in many]
        names = (["rowid"] if has_rowids else []) + columns
        db.executemany(f"INSERT OR IGNORE INTO t{table}({', '.join(names)}) VALUES (?{', ?' * (len(names) - 1)})", many)
        if rng.random() < 0.5:
            db.execute(f"DELETE FROM t{table} WHERE {'rowid % 3 = 0' if has_rowids else 'length(c0) = 4'}")
    db.commit()
    db.close()


def damaged(content, rng, size):
    content = bytearray(content)
    pages = len(content) // size
    how = rng.randrange(4)
    if how == 0:  # Any bytes
        for _ in range(rng.choice([1, 3, 30])):
            content[rng.randrange(len(content))] = rng.randrange(256)
    elif how == 1:  # Bytes at the start of pages, where their kinds, counts and places are
        for _ in range(rng.choice([1, 5, 20])):
            page = rng.randrange(pages)
            at = page * size + (0 if page else 100) + rng.randrange(40)
            content[at] = rng.choice([0, 1, 2, 5, 10, 13, 255, rng.randrange(256)])
    elif how == 2:  # The number of another page
        for _ in range(rng.choice([1, 4])):
            at = rng.randrange(pages) * size + rng.choice([0, 8, size - 4, rng.randrange(size - 4)])
            content[at:at + 4] = struct.pack(">I", rng.randrange(pages + 2))
    else:  # The end is missing
        del content[rng.randrange(1, len(content)):]
        if rng.random() < 0.5 and len(content) >= 32:
            content[28:32] = bytes(4)
    return content


def made(folder, seed, size, shell):
    rng = random.Random(f"{seed} {size}")
    for reserved in (0, rng.choice([1, 2, 3, 4, 8, 12, 32])):
        for vacuum in (0, 1):
            path = folder / f"{size}-{reserved}-{vacuum}.db"
            whole(shell, path, rng, size, reserved, vacuum)
            content = path.read_bytes()
            if len(content) <= 3_000_000:
                for number in range(12):
                    (folder / f"{path.stem}-damaged{number}.db").write_bytes(damaged(content, rng, size))


if __name__ == "__main__":
    kind, folder, one, other = sys.argv[1], Path(sys.argv[2]), sys.argv[3], int(sys.argv[4])
    folder.mkdir(parents=True, exist_ok=True)
    if kind == "fuzz":
        fuzz(folder, int(one), other)
    else:
        made(folder, one, other, sys.argv[5])
