# sqlite4

SQLite's storage, written anew in [Rattle](https://github.com/anthropics/rattle) with formal proofs, and a Dart package that brings it to Android and iOS.

**This is an experiment.** So far it reads existing databases: whole tables, and single rows by their rowids or with an index. It can't write yet, and it doesn't run SQL. Rattle is an unmaintained research preview, whose authors advise against production use. This project has no connection to the SQLite project.

| | |
|---|---|
| [packages/sqlite4](packages/sqlite4) | The Dart package, with an example app. It is [on pub.dev](https://pub.dev/packages/sqlite4). |
| [crates](crates) | The proven code: each crate has its source, its specification and its proofs |
| [RESULTS.md](RESULTS.md) | What each phase built, proved, compared and measured |
| [docs/TRUST.md](docs/TRUST.md) | What is proven, what is only tested, and what is assumed |

## How it gets to a phone

1. Rattle's prover checks the code against its contracts, and writes out the intermediate code that it has proven.
2. `tools/translate` turns that into C. No proof covers this step, so it has many tests.
3. clang compiles the C for each phone, and the Dart package loads the result.

## Where it is

| Phase | | |
|---|---|---|
| 0–2 | Tools, integers and rows, first libraries for phones | Done |
| 3 | Reading whole tables | Done |
| 4 | Finding rows by rowid and by index | Done |
| 5–6 | Inserting, updating and deleting rows | Next |
| 7 | Commits that survive a crash | |
| 8–12 | SQL, from the parser to a planner that uses indexes | |
| 13–14 | A speed pass, then locks and write-ahead logs | |

## Working on it

This needs Docker with 16 GB of memory, and a Mac for the native tests.

```sh
docker/run.sh prove     # proves every crate, and checks that planted bugs are refused
docker/run.sh diff      # compares with SQLite 3.55.0 in the x86-64 container
tests/arm64.sh          # the same natively on the Mac, plus the tests of the translator and the C library
tests/phones.sh         # the C library on the iOS simulator, the Android emulator and other Android processors
bench/run.sh            # speed tables
tools/package.sh        # hands the proven code to the Dart package
```
