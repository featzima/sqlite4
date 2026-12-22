"""Workloads cut out of SQLite's own benchmark, speedtest1, written out as plain SQL."""
import re
import subprocess
from pathlib import Path


def sections(script, first, last):
    """The SQL of benchmark tests number first to last."""
    text, keep = [], False
    for line in script.open():
        if begin := re.match(r"-- begin test (\d+)", line):
            keep = first <= int(begin[1]) <= last
        if keep:
            text.append(line)
        if line.startswith("-- end test"):
            keep = False
    if not text:
        raise SystemExit(f"{script} has no tests from {first} to {last}")
    return "".join(text)


def prepare(sqlite_folder, folder, size):
    """Writes the scripts and databases once. Returns {name: (database, script)}."""
    folder = Path(folder) / f"speedtest1-{size}"
    done = folder / "done"
    script = folder / "all.sql"
    cuts = {"inserts": (100, 120), "scans": (130, 145), "index lookups": (160, 170)}
    if not done.exists():
        folder.mkdir(parents=True, exist_ok=True)
        subprocess.run([f"{sqlite_folder}/speedtest1", "--size", str(size), "--testset", "main",
                        "--script", script, ":memory:"], check=True, stdout=subprocess.DEVNULL)
        for name, (first, last) in cuts.items():
            (folder / f"{name}.sql").write_text(sections(script, first, last))
        for database, last in {"plain": 120, "indexed": 150}.items():
            path = folder / f"{database}.db"
            path.unlink(missing_ok=True)
            subprocess.run([f"{sqlite_folder}/sqlite3", path], check=True, stdout=subprocess.DEVNULL,
                           input=sections(script, 100, last).encode())
        done.touch()
    databases = {"inserts": ":memory:", "scans": folder / "plain.db", "index lookups": folder / "indexed.db"}
    work = {name: (str(databases[name]), str(folder / f"{name}.sql")) for name in cuts}
    work["whole benchmark"] = (":memory:", str(script))
    return work
