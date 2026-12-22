"""compare.py LEFT RIGHT INPUT...: runs two programs on the same inputs and compares what they print.

LEFT and RIGHT are command lines. Each gets every INPUT file on its standard input. The output and
the exit status have to be equal, byte for byte. Exits with 1 if any input shows a difference.
"""
import os
import shlex
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from itertools import zip_longest


def run(command, source, output):
    with open(source, "rb") as given:
        done = subprocess.run(shlex.split(command), stdin=given, stdout=output, stderr=subprocess.STDOUT)
    output.seek(0)
    return done.returncode


def first_difference(left, right):
    """Returns (number of different lines, the first of them, number of lines)."""
    different, first, number = 0, None, 0
    for number, (a, b) in enumerate(zip_longest(left, right), 1):
        if a != b:
            different += 1
            first = first or (number, a, b)
    return different, first, number


def compare(commands, source):
    with tempfile.TemporaryFile() as left, tempfile.TemporaryFile() as right:
        with ThreadPoolExecutor(2) as pool:
            codes = list(pool.map(run, commands, [source] * 2, [left, right]))
        different, first, lines = first_difference(left, right)
    report = []
    if codes[0] != codes[1]:
        report.append(f"  exit status {codes[0]} and {codes[1]}")
    if different:
        number, a, b = first
        report += [f"  {different} of {lines} lines differ, first line {number}:", f"    left:  {a}", f"    right: {b}"]
    return source, lines, report


def main():
    if len(sys.argv) < 4:
        raise SystemExit(__doc__)
    commands, sources = sys.argv[1:3], sys.argv[3:]
    total = failed = 0
    with ThreadPoolExecutor(max(1, (os.cpu_count() or 2) // 2)) as pool:
        for source, lines, report in pool.map(lambda it: compare(commands, it), sources):
            total += lines
            if report:
                failed += 1
                print(f"DIFFERENT: {source}", *report, sep="\n")
    print(f"{len(sources)} inputs, {total} lines compared, {failed} inputs differ")
    sys.exit(failed > 0)


if __name__ == "__main__":
    main()
