"""Phase 0: is the speed harness quiet, and does it notice a slower program? Both sides are SQLite."""
import sys

from harness import Workload, compare
from speedtest1 import prepare

sqlite = "build/sqlite/arm64"
shell = f"{sqlite}/sqlite3"
work = prepare(sqlite, "build/bench", 50)

print("SQLite against itself, so the right answer is 1:\n")
same = [Workload(name, [shell, database], [shell, database], script) for name, (database, script) in work.items()]
quiet = compare(same, runs=9, gate=1.05)

print("\nSQLite doing the work twice, against once. The right answer is 2, and the gate has to be missed:\n")
database, script = work["index lookups"]
read = f".read '{script}'"
twice = Workload("index lookups", [shell, database, read, read], [shell, database, read])
noticed = not compare([twice], runs=5, gate=1.5)

sys.exit(not (quiet and noticed))
