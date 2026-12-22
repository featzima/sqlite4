"""Compares the speed of our program with SQLite's on the same workloads.

Where a compiler happens to place code can change a loop's time by up to half (Rattle issue #112),
and this Mac moves processes between fast and slow cores. So the two programs take turns, each
workload is judged by its median, and a gate looks at several workloads together.
"""
import math
import os
import statistics
import time
from dataclasses import dataclass


@dataclass
class Workload:
    name: str
    ours: list[str]  # command line of our program
    sqlite: list[str]  # command line of SQLite doing the same work
    stdin: str = os.devnull


def run_once(command, stdin):
    """Runs a command, discards what it prints, and returns its wall and processor seconds."""
    with open(stdin, "rb") as source, open(os.devnull, "wb") as sink:
        start = time.perf_counter()
        actions = [(os.POSIX_SPAWN_DUP2, source.fileno(), 0), (os.POSIX_SPAWN_DUP2, sink.fileno(), 1)]
        pid = os.posix_spawnp(command[0], command, os.environ, file_actions=actions)
        _, status, usage = os.wait4(pid, 0)
        wall = time.perf_counter() - start
    if status != 0:
        raise SystemExit(f"{' '.join(command)} < {stdin} failed with status {status}")
    return wall, usage.ru_utime + usage.ru_stime


def compare(workloads, runs, gate=None, clock="processor", run=run_once):
    """Prints a table of our time relative to SQLite's. Returns False if the gate is missed."""
    pick = {"wall": 0, "processor": 1}[clock]
    print(f"| Workload ({clock} time, median of {runs}) | Ours, ms | SQLite, ms | Ours / SQLite | Middle half of runs |")
    print("|---|---|---|---|---|")
    ratios = []
    for work in workloads:
        ours, sqlite = [], []
        for turn in range(runs + 1):
            pair = [(ours, work.ours), (sqlite, work.sqlite)]
            for times, command in pair if turn % 2 else reversed(pair):
                seconds = run(command, work.stdin)[pick]
                if turn > 0:  # the first round only warms up caches
                    times.append(seconds)
        ratio = statistics.median(ours) / statistics.median(sqlite)
        low, _, high = statistics.quantiles([a / b for a, b in zip(ours, sqlite)], n=4)
        print(f"| {work.name} | {statistics.median(ours) * 1000:.1f} | {statistics.median(sqlite) * 1000:.1f} "
              f"| {ratio:.3f} | {low:.3f} to {high:.3f} |", flush=True)
        ratios.append(ratio)
    overall = math.exp(statistics.fmean(math.log(r) for r in ratios))
    met = gate is None or overall <= gate
    verdict = "" if gate is None else f", gate {gate}: {'met' if met else 'MISSED'}"
    print(f"\nOverall (geometric mean): {overall:.3f}{verdict}")
    return met
