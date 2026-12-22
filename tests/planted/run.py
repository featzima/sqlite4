"""Checks that the prover refuses every planted bug, and for the reason that was planted.

It edits the copy of the project that docker/run.sh makes, and never the real files.
Some edits are harmless and have to prove, which shows that a refusal comes from the bug itself.
"""
import subprocess
import sys
import time
from pathlib import Path

from cases import CASES

copy = Path("/src")


def attempt(case):
    """Builds the edited crate. Returns None if that ends as it should, and otherwise what went wrong."""
    folder = copy / case.target.removeprefix("//")
    originals = {}
    try:
        for name, old, new in case.edits:
            file = folder / name
            text = file.read_text()
            originals.setdefault(file, text)
            if old not in text:
                return f"{name} doesn't have the text: {old}"
            file.write_text(text.replace(old, new))
        done = subprocess.run(["bazel", "build", "--noshow_progress", case.target], cwd=copy, text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    finally:
        for file, text in originals.items():
            file.write_text(text)
    if case.refused is None:
        return None if done.returncode == 0 else f"a harmless edit was refused:\n{done.stdout}"
    if done.returncode == 0:
        return "THE BUG WAS PROVEN"
    return None if case.refused in done.stdout else f"refused, but not for `{case.refused}`:\n{done.stdout}"


def main():
    if Path(__file__).resolve().parents[2] != copy:
        raise SystemExit("run this with docker/run.sh prove")
    wanted = sys.argv[1:]
    cases = [case for case in CASES if not wanted or case.target in wanted]
    failures = 0
    for case in cases:
        start = time.monotonic()
        problem = attempt(case)
        outcome = "refused" if case.refused else "still proves"
        print(f"{'FAILED' if problem else outcome}: {case.target}, {case.title} ({time.monotonic() - start:.0f} s)", flush=True)
        if problem:
            failures += 1
            print(problem)
    print(f"{len(cases)} edits tried, {failures} ended wrongly")
    sys.exit(failures > 0 or not cases)


if __name__ == "__main__":
    main()
