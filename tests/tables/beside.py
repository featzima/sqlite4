"""beside.py OURS SQLITE SHELL COMMAND...: databases with a journal, a write-ahead log or a symbolic link.

SQLite's shell makes each case, and the files are copied while it is at work, as if it had been stopped there. Ours has
to refuse them if their newest rows aren't in the database's own file. After SQLite has put the files in order, and for
all other cases at once, ours has to give the rows that are there once SQLite has put a copy in order. SQLITE is the
program of sqlite.c, which reads nothing but the database's own file. COMMAND makes both print the rows of a file.
`$PUSH FOLDER` takes a folder to where OURS runs.
"""

import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ours, sqlite, shell = (os.path.abspath(word) for word in sys.argv[1:4])
command, push = sys.argv[4:], os.environ.get("PUSH", "true")
JOURNAL, LOG, UNOPENED = "has a journal", "has a log", "can't open"
TABLE = """PRAGMA cache_size = 4;
CREATE TABLE t(a INTEGER PRIMARY KEY, b TEXT);
INSERT INTO t SELECT value, printf('row %d %s', value, hex(zeroblob(60))) FROM generate_series(1, 900);
"""
CHANGE = "UPDATE t SET b = 'changed ' || b WHERE a % 3 = 0;\n"
SMALL = "BEGIN;\nUPDATE t SET b = 'x' WHERE a = 1;\n"


def sql(folder, text):
    said = subprocess.run([shell, "-bail", "t.db"], input=text, text=True, capture_output=True, cwd=folder)
    if said.returncode or said.stderr:
        raise SystemExit(f"SQLite's shell says {said.stderr}")
    return said.stdout


def said_by(program, path):
    """What a program says of a file's rows, without the file's name."""
    if program == ours:
        subprocess.run([push, str(path.parent)], check=True)
    said = subprocess.run([program, *command, str(path)], capture_output=True, text=True)
    if said.returncode:
        raise SystemExit(f"{program} ended with {said.returncode}: {said.stderr[-300:]}")
    return said.stdout.split(f"{path.name}: ", 1)[-1]


def stopped(text):
    """The files as they are after this SQL, before the shell closes the database."""
    def make(folder):
        work = folder / "work"
        work.mkdir()
        copies = "".join(f".system cp t.db{ending} .. 2> /dev/null || true\n" for ending in ("", "-journal", "-wal"))
        sql(work, text + copies)
    return make


def ended(text):
    return lambda folder: sql(folder, text)


def empty(ending):
    def make(folder):
        (folder / "t.db").touch()
        (folder / f"t.db{ending}").write_bytes(b"\xd9\xd5\x05\xf9 no journal of this file" * 40)
    return make


def linked(make, *links):
    """The same files in the folder `at`, and symbolic links that lead to them. The last one is t.db. {} is this folder."""
    def make_links(folder):
        (folder / "at").mkdir()
        make(folder / "at")
        for name, target in links:
            os.symlink(target.format(folder if push == "true" else "."), folder / name)
    return make_links


def unreadable(make, ending):
    def make_so(folder):
        make(folder)
        (folder / f"t.db{ending}").chmod(0)
    return make_so


CUT = stopped("PRAGMA journal_mode = DELETE;\n" + TABLE + "BEGIN;\n" + CHANGE)
LOGGED = stopped("PRAGMA journal_mode = WAL;\n" + TABLE + "PRAGMA wal_checkpoint(TRUNCATE);\n" + CHANGE)
WHOLE = ended(TABLE + CHANGE)
CASES = {  # each with what ours has to say, or None for the rows
    "a transaction that was cut short": (CUT, JOURNAL),
    "one that hadn't changed the database yet":  # SQLite clears the journal's start until the disk has all of it.
        (stopped("PRAGMA journal_mode = DELETE;\n" + TABLE + SMALL), None),
    "one like that, but without waiting for the disk":
        (stopped("PRAGMA journal_mode = DELETE;\nPRAGMA synchronous = OFF;\n" + TABLE + SMALL), JOURNAL),
    "a journal whose start was cleared": (stopped("PRAGMA journal_mode = PERSIST;\n" + TABLE + CHANGE), None),
    "a journal that was cut to nothing": (stopped("PRAGMA journal_mode = TRUNCATE;\n" + TABLE + CHANGE), None),
    "no journal any more": (stopped("PRAGMA journal_mode = DELETE;\n" + TABLE + CHANGE), None),
    "a log with newer pages": (LOGGED, LOG),
    "a log whose pages are in the database, too":
        (stopped("PRAGMA journal_mode = WAL;\n" + TABLE + CHANGE + "PRAGMA wal_checkpoint(PASSIVE);\n"), LOG),
    "a log that was cut to nothing":
        (stopped("PRAGMA journal_mode = WAL;\n" + TABLE + CHANGE + "PRAGMA wal_checkpoint(TRUNCATE);\n"), None),
    "a database for a log, without one": (ended("PRAGMA journal_mode = WAL;\n" + TABLE + CHANGE), None),
    "an empty file with a journal": (empty("-journal"), None),
    "an empty file with a log": (empty("-wal"), None),
    "a link": (linked(WHOLE, ("t.db", "at/t.db")), None),
    "a link to a database with a journal": (linked(CUT, ("t.db", "at/t.db")), JOURNAL),
    "a link to one with a log": (linked(LOGGED, ("t.db", "{}/at/t.db")), LOG),
    "a link to a link to one with a journal":
        (linked(CUT, ("at/other.db", "t.db"), ("t.db", "at/../at/other.db")), JOURNAL),
    "a link to nothing": (linked(WHOLE, ("t.db", "at/none.db")), UNOPENED),
    "a link to itself": (linked(WHOLE, ("t.db", "t.db")), UNOPENED),
    "no file": (lambda folder: None, UNOPENED),
}
if os.geteuid() != 0:
    CASES["a journal that can't be read"] = (unreadable(CUT, "-journal"), UNOPENED)
    CASES["a database that can't be read"] = (unreadable(WHOLE, ""), UNOPENED)


def check(name, folder):
    make, refusal = CASES[name]
    folder.mkdir()
    make(folder)
    path = folder / "t.db"
    before = {it: it.read_bytes() for it in folder.rglob("t.db*") if it.is_file() and os.access(it, os.R_OK)}
    first = said_by(ours, path)
    if any(it.read_bytes() != bytes for it, bytes in before.items()):
        return "ours changed a file"
    if refusal is not None and first != refusal + "\n":
        return f"ours says {first[:60]!r}, not that it {refusal}"
    if refusal == UNOPENED:
        return None
    ordered = folder.with_name(folder.name + "-ordered")
    shutil.copytree(folder, ordered, symlinks=True)
    sql(ordered, "SELECT count(*) FROM sqlite_schema;\n")
    if refusal is not None:
        first = said_by(ours, ordered / "t.db")
    expected = said_by(sqlite, ordered / "t.db")
    if first != expected:
        return f"ours says {first[:60]!r}, and SQLite {expected[:60]!r}"
    if "empty" not in name and first.count("\n") < 900:
        return f"SQLite has no rows for it: {expected[:60]!r}"
    return None


with tempfile.TemporaryDirectory() as work:
    wrong = 0
    for number, name in enumerate(CASES):
        problem = check(name, Path(work, str(number)))
        if problem:
            wrong += 1
            print(f"{name}: {problem}")
print(f"{len(CASES)} databases with files beside them, {wrong} wrong")
sys.exit(wrong > 0)
