"""lookups.py OURS SQLITE SHELL FOLDER COLUMNS ENOUGH COUNT SEED: looks up rows in each database file of the folder.

SQLITE is the program of sqlite.c, beside this file. It makes the lookups for a file, about the tables and indexes that its
schema has. A damaged copy, whose name has `-damaged` in it, gets those of the whole file. Then both programs answer them.

If SQLite's own integrity check finds no fault with a file, all answers have to be the same. If it does, ours may also say
that the file is damaged. An index that isn't whole or is out of order has no right answer: what a search finds depends on
where it looks first, and SQLite may even give rows that don't have the values it was asked for.

`$PUSH FOLDER` takes a folder to where OURS runs, and `$PER_RUN` is how many files a program gets at once.
"""

import os
import subprocess
import sys
from pathlib import Path

ours, sqlite, shell, folder, columns, enough, count, seed = sys.argv[1:]
folder = Path(folder)


def run(program, *words):
    said = subprocess.run([program, *map(str, words)], capture_output=True, text=True, errors="replace", stdin=subprocess.DEVNULL)
    if said.returncode:
        raise SystemExit(f"{program} ended with {said.returncode}: {said.stderr[-300:]}")
    return said.stdout


def answers(program, pairs, together):
    """What a program says of each file, in a line for so many lookups"""
    found, per_run = {}, int(os.environ.get("PER_RUN", "200"))
    for start in range(0, len(pairs), per_run):
        lines = run(program, "lookups", columns, enough, together, *(path for pair in pairs[start:start + per_run] for path in pair))
        for line in lines.splitlines():
            if ":" in line:
                name, _, why = line.partition(":")
                found[name] = [why]
            else:
                found[name].append(line)
    return found


def main():
    paths = sorted(folder.glob("*.db"))
    for number, path in enumerate(paths):
        if "-damaged" not in path.name:
            subprocess.run([sqlite, "keys", path, f"{path}.keys", count, str(int(seed) + number)], capture_output=True)
    pairs = [(path, path.with_name(f"{path.name.removesuffix('.db').split('-damaged')[0]}.db.keys")) for path in paths]
    pairs = [(path, keys) for path, keys in pairs if keys.exists() and keys.stat().st_size]
    if not pairs:
        raise SystemExit("no file has a schema with something to look up")
    subprocess.run([os.environ.get("PUSH", "true"), str(folder)], check=True)
    right, given = answers(sqlite, pairs, 1000), answers(ours, pairs, 1000)
    lookups = sum(int(lines[-1].split()[0]) + 1 for lines in right.values() if len(lines) > 1)
    wrong = refused = unsure = 0
    others = [(path, keys) for path, keys in pairs if given.get(path.name) != right[path.name]]
    if others:
        right, given = answers(sqlite, others, 1), answers(ours, others, 1)
    for path, _ in others:
        check = subprocess.run([shell, path, "PRAGMA integrity_check"], capture_output=True, text=True, errors="replace")
        for a, b in zip(given[path.name], right[path.name], strict=True):
            if a == b.removesuffix(" without order"):
                continue
            if check.stdout != "ok\n" and a.endswith(" damaged"):
                refused += 1
            elif check.stdout != "ok\n" and b != b.removesuffix(" without order"):
                unsure += 1
            else:
                wrong += 1
                if wrong <= 3:
                    print(f"{path.name}: {a!r} and not {b!r}")
    print(f"{len(pairs)} files, {lookups} lookups, {wrong} wrong, {refused} refused after damage, {unsure} without order")


main()
