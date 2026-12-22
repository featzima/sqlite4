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
