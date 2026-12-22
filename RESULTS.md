# Results

One section per phase. A phase is done when its proofs pass, planted bugs are refused, its answers match SQLite 3.55.0 and its speed meets the gate.

To repeat the measurements:

```sh
docker/run.sh prove    # proofs and planted bugs
docker/run.sh diff     # comparison with SQLite, x86-64 Linux
tests/arm64.sh         # the same comparison, natively on the Mac
bench/run.sh           # speed tables
```

## Phase 0: toolchain and test tools

Measured on 22 December 2026 on a MacBook Air M4 with Docker Desktop (16 GB of memory).

| Check | Result |
|---|---|
| Rattle runs in Docker on Apple silicon | Yes. AVX2, BMI2, LZCNT and FMA instructions give the documented results under emulation. |
| Compiler | SHA-256 `f33002fb…47e0`, the same file that six independent builds produced |
| Rattle's logic and standard library | All proofs rechecked here, 59 steps in 15 minutes, no failures |
| Sample program `cat` | Proven down to its x86-64 executable, with no axioms |
| Planted bugs in `cat` | 4 of 4 refused, each for the planted reason. A harmless edit still proves. |
| SQLite against its own expected answers | 10,706 sqllogictest tests, 0 errors, on both the arm64 and the x86-64 build |
| arm64 SQLite against x86-64 SQLite | 233,474 lines of output, no difference |
| The test tools notice mistakes | 4 of 4 planted mistakes noticed |

### Speed baselines

SQLite 3.55.0 built with `clang -O2`, running natively on the Mac. The workloads come from SQLite's own benchmark, speedtest1, at size 50.

| Workload | SQLite, ms |
|---|---|
| Inserts | 65 |
| Scans without an index | 93 |
| Index lookups | 86 |
| Whole benchmark | 866 |

The speed harness measures SQLite against itself as 0.999 (single workloads 0.994 to 1.003), so differences below about 2% are noise. It measures doubled work as 1.94.

## Phase 1: integers and rows

Measured on 22 December 2026 on the same Mac. Three small crates now read and write SQLite's variable-length integers (`varint`) and rows (`rowcodec`). Both use `bytes`, which writes bytes at a position.

| Check | Result |
|---|---|
| Proofs | All three crates are proven, and so is the test program, down to its x86-64 executable. No axioms, and nothing is marked unproved. |
| Planted bugs | 22 of 22 refused, each for the planted reason. 3 harmless edits still prove. |
| Same answers as SQLite | 1,000,000 integers and 1,000,000 rows, half read and half written: no difference |
| Longest row | Both write a row of 1,000,000,000 bytes, and both refuse one more |
| Speed | 0.89 of SQLite's time, gate 1.5: met |

### What is proven

- **Reading** always ends, whatever the bytes are, never crashes unless memory runs out, and gives exactly what the specification says. Damaged rows are reported as damaged.
- **Writing** puts exactly the specified bytes at the given place and changes nothing around them.
- **Round trip:** a written integer reads back as the same number, whatever follows it. A written row with at least one column reads back as the same row. The one exception is a double that is not a number (NaN), which becomes NULL, as in SQLite.

These claims are only as good as the specification, which is short enough to read: 123 lines in the `specs/Lib.antt` of the three crates. Two of the planted bugs make the same mistake in the code and in the specification, and the round trip catches both.

### Speed

Processor time, median of 9 runs. Both programs ran in the x86-64 container, so these numbers are emulated and only show a trend. Native arm64 numbers come with Phase 2.

| Workload | Ours, ms | SQLite, ms | Ours / SQLite |
|---|---|---|---|
| Read small integers | 131 | 201 | 0.65 |
| Read all sizes | 127 | 170 | 0.75 |
| Write small integers | 62 | 80 | 0.78 |
| Write all sizes | 213 | 238 | 0.90 |
| Read rows, typical | 149 | 157 | 0.95 |
| Write rows, typical | 180 | 153 | 1.18 |
| Read rows, index entry | 195 | 217 | 0.90 |
| Write rows, index entry | 225 | 171 | 1.31 |
| Read rows, 20 numbers | 257 | 519 | 0.49 |
| Write rows, 20 numbers | 298 | 199 | 1.49 |
| **Overall (geometric mean)** | | | **0.89** |

The weakest spot is writing rows that hold many numbers, at 1.49. Ours writes a number byte by byte, which the speed pass in Phase 13 can improve.

### Effort

| | Lines |
|---|---|
| Code | 318 |
| Contracts in the code | 55 |
| Specification | 123 |
| Lemmas and proofs | 1,014 |

That is 3.2 lines of proof for each line of code. Rattle's own examples need 3 to 10. Proving the three crates from nothing takes about 30 seconds, and getting there took about 65 trial checks.

### Worth knowing

- **SQLite reads past the end of some damaged rows.** If a row ends inside the length of its own header, SQLite goes on with the bytes behind it, so its answer depends on what lies there. Ours reports damage. The comparison runs SQLite twice with different bytes behind the row, and counts an answer that changes as damage.
- **The contracts are stronger than planned.** The plan only asked for the round trip. The contracts now fix the exact bytes, and the round trip is proven from them.
- **Rows are written straight into the caller's buffer.** The plan had functions that return new memory. This was the fastest of the designs that I timed, and Phase 5 can write rows directly into pages.
- **Only the current schema format (4) is written.** Older files store the integers 0 and 1 differently. Reading handles both.
