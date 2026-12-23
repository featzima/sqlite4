# Results

One section per phase. A phase is done when its proofs pass, planted bugs are refused, its answers match SQLite 3.55.0 and its speed meets the gate.

To repeat the measurements:

```sh
docker/run.sh prove    # proofs and planted bugs
docker/run.sh diff     # comparison with SQLite, x86-64 Linux
tests/arm64.sh         # the same comparison, natively on the Mac
tests/phones.sh        # and on the Android emulator and the iOS simulator, with both apps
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

These claims are only as good as the specification, which is short enough to read: 123 lines in the `specs` folders of the three crates, without comments. Two of the planted bugs make the same mistake in the code and in the specification, and the round trip catches both.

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

## Phase 2: on Android and iOS

Measured on 22 December 2026 on the same Mac. The code of Phase 1 is now a C library of 18 functions, and a small Kotlin app and a small Swift app call it.

| Check | Result |
|---|---|
| Proofs | The functions behind the C interface are proven too, for all arguments. No axioms, and nothing is marked unproved. |
| Planted bugs | 49 of 49 refused, 23 of them new. 5 harmless edits still prove. |
| Same answers as SQLite | 2,000,000 lines on each platform, no difference: natively on the Mac, in the iOS 27.2 simulator, in the Android 17 emulator, and with the x86-64 Android library in the Linux container |
| Both apps | About 10,000 checks each, no difference |
| Threads that an app starts | 48,000 short-lived threads leave no memory behind on any platform, and the test would notice 80 bytes from each. The thread sanitizer finds no race. |
| Speed on arm64 | 1.36 times SQLite's time for our program and 1.72 for the C library on the Mac, 1.47 and 1.92 on Android. Gate 2: met |
| Size | About 60 KB for each processor |

**Real phones are still to come.** Everything ran on this Mac's own arm64 processor, in the simulator and the emulator. The Swift app also builds for a real iPhone, but it hasn't run on one. The x86-64 library ran on Linux and not on Android itself, because this Mac's emulator only takes arm64 systems.

### A different way than planned

The plan was to use someone else's arm64 version of Rattle. The first one on the list, xymoxy's, gave right answers but missed the gate: it took 3.70 times SQLite's time, where 2 is allowed, and it doesn't optimise libraries at all. So the code now takes this way:

1. Rattle's prover writes out the intermediate code that it has just proven.
2. A translator that I wrote for this project turns it into C (`tools/translate`).
3. clang builds that C for each phone, like the C code of any other app.

This has three advantages: it is more than twice as fast, it works on iOS, which none of the ports claims, and apart from Rattle it needs no code from other projects. The price is that the translator has no proof, only tests. [docs/TRUST.md](docs/TRUST.md) says exactly what is proven, tested and assumed.

**x86-64 for Android takes the same way.** The plan had Rattle's own compiler there, but its code needs a processor with AVX2. Android doesn't promise that, so the library could crash on some devices.

### How the translator is tested

| Check | Result |
|---|---|
| A program that uses each part of the language in awkward ways | 65,450 lines of output, the same from Rattle's proven compiler and from our C |
| Parts of the language that the library uses | 119, and a comparison has run each of them |
| Mistakes planted in the translator | 29 of 29 noticed |
| Mistakes planted in the C interface around the proven code | 15 of 15 noticed |

### Speed

Processor time against SQLite, both built by clang for arm64. The program is the one from Phase 1. The C library does the same work through its public functions, as an app would.

| Ours / SQLite | Program, Mac | Library, Mac | Program, Android | Library, Android |
|---|---|---|---|---|
| Read small integers | 1.68 | 3.02 | 1.59 | 2.84 |
| Read all sizes | 1.62 | 2.05 | 1.48 | 1.93 |
| Write small integers | 1.64 | 2.61 | 1.60 | 2.46 |
| Write all sizes | 0.96 | 1.18 | 1.05 | 1.41 |
| Read rows, typical | 1.11 | 1.46 | 1.09 | 1.56 |
| Write rows, typical | 1.97 | 1.84 | 2.08 | 2.10 |
| Read rows, index entry | 0.91 | 1.21 | 1.00 | 1.30 |
| Write rows, index entry | 2.23 | 2.31 | 2.09 | 2.25 |
| Read rows, 20 numbers | 0.48 | 0.67 | 1.13 | 1.66 |
| Write rows, 20 numbers | 2.33 | 2.41 | 2.22 | 2.25 |
| **Overall (geometric mean)** | **1.36** | **1.72** | **1.47** | **1.92** |

Median of 9 runs, in processor time. The gate is for the overall number.

- **The library on Android is close to the limit.** A second run gave 1.94. My first measurement there was 2.19, which missed the gate. Since then the row code got faster, the clock is finer, and one loop is fairer: it used to build each row again before writing it, which SQLite's side doesn't do.
- **Small integers cost a call each** through the library, while SQLite does that work in place. From Phase 3 on this work happens inside the library, without such calls.
- **Writing rows is the weakest spot,** at about twice SQLite's time. Our code goes over each row three times. Phase 5, which puts rows into pages, is the place to improve that.

### Worth knowing

- **Faster on Android, with the same contracts.** Two rules in the row code now count limits instead of branching at each. Rows take about 10% less time on Android, and the Mac shows no clear difference. The prover accepted the new code without a new lemma.
- **The official x86-64 build now measures 1.01 instead of 0.89.** Most of that is reading rows, and the new rules aren't the cause. The same reading code, instruction for instruction, takes 1.2 to 1.4 times as long when it lands at another address. Rattle is known for such effects ([issue #112](https://github.com/anthropics/rattle/issues/112)). Phase 1's gate of 1.5 is still met.
- **A forbidden NULL ends the program,** and the message names the function. Other wrong pointers can't be noticed, as in any C library.
- **The apps work on copies.** Nothing that another thread does to a Kotlin array can reach the proven code.

### Effort

Counted as in Phase 1, without blank lines and comments.

| | Lines |
|---|---|
| C interface: code | 125 |
| C interface: contracts, specification, proofs | 27, 35 and 26 |
| Translator, with its C part | 1,761 |
| Tests of the translator | 1,112 |
| Kotlin and Swift bindings, with the C that Kotlin needs | 250 |

## Phase 3: reading whole tables

Measured on 22 December 2026 on the same Mac. The code now opens a database file, walks through the B-tree of a table and gives its rows. It also reads `CREATE TABLE` statements, to know the columns. On top of it there is a first Dart package, [packages/sqlite4](packages/sqlite4), which lists and reads the tables of a database on Android and iOS.

| Check | Result |
|---|---|
| Proofs | All crates and test programs are proven. No axioms, and nothing is marked unproved. |
| Planted bugs | 125 of 125 refused, 76 of them new. 11 harmless edits still prove. |
| Same tables as SQLite | 10,877 database files, no difference in 691,851 lines of output. 10,461 of them come from SQLite's own tests with damaged files. The others are new, with every page size from 512 to 65,536 bytes, and most of them are damaged too. |
| The same on phones | Each file read in three ways through the C library, no difference. This ran in the iOS simulator, in the Android emulator, and in the Linux container with the libraries for Android's three other processors. |
| Same reading of SQL | 1,099,304 texts split into the same words, and the same columns for 539,562 tables |
| Journals, logs and links beside a file | 21 cases, always SQLite's decision |
| Speed | 0.97 of SQLite's time for whole records on the Mac, and 0.92 for all values through the C library. On Android 0.98 and 0.86. Gate 2: met |
| Dart package | 82 tests, most of them against SQLite's own shell, and 4 in the example app on the iOS simulator |

### What is proven

- **Exactly the right rows.** Reading a table gives the rows that the specification defines, in their order, and then says whether the table ended there or is damaged.
- **It always ends and never crashes,** whatever is in the file: pages that point back to themselves, chains without an end, wrong counts and wrong places.
- **The cache can't be seen.** The specification knows only the file. That the code keeps 512 pages in memory changes no answer.

A proof can't look into a file. It is about every content that fits what the system answered, and a second proof shows that the real content is one of them if the system tells the truth.

Two parts are proven safe, but their answers are only tested, as planned for SQL: reading `CREATE TABLE`, and looking for a journal or a log beside the file.

### Speed

Processor time against SQLite, both built by clang for arm64. The database has 50 MB, and each run opens it anew. *Records* are the raw bytes of each row. *Values* are all columns, read through the public functions, as an app does it.

| Ours / SQLite | Records, Mac | Values, Mac | Records, Android | Values, Android |
|---|---|---|---|---|
| 200,000 people, 6 columns | 0.95 | 0.75 | 0.92 | 0.69 |
| 30,000 texts of 200 to 900 letters | 0.94 | 0.90 | 0.88 | 0.84 |
| 300,000 rows of integers | 0.88 | 0.77 | 0.91 | 0.70 |
| 300 blobs of 10 to 60 KB | 1.13 | 1.35 | 1.24 | 1.35 |
| **Overall (geometric mean)** | **0.97** | **0.92** | **0.98** | **0.86** |

Median of 9 runs. In the x86-64 container, records take 1.01 of SQLite's time.

- **Many small rows are the strong side,** since one call gives a whole batch of them. SQLite needs a call for each value.
- **Large blobs are the weak side.** SQLite reads their pages straight into the row. Ours takes them through its cache, and then copies the value from the row into the batch.
- **Skipping columns is missing.** If a table ends with large blobs and nobody wants them, SQLite doesn't read them, and ours does. It then takes about 7 times as long. This is planned for the SQL phases, which know what a query needs.

In Dart, against the popular package [sqlite3](https://pub.dev/packages/sqlite3) with the same SQLite 3.55.0, reading all values on the Mac:

| | sqlite4 | sqlite3 | Ours / sqlite3 |
|---|---|---|---|
| 200,000 people, 6 columns | 35 ms | 80 ms | 0.44 |
| 30,000 texts of 200 to 900 letters | 13 ms | 18 ms | 0.72 |
| 300,000 rows of integers | 17 ms | 63 ms | 0.28 |
| 300 blobs of 10 to 60 KB | 2.7 ms | 1.8 ms | 1.46 |

This compares only what ours can do. The package `sqlite3` runs any SQL.

### Worth knowing

- **Proven safe doesn't mean right.** The SQL reader had passed its proof of safety, and the first comparison with SQLite still found a wrong answer. This is why everything that is only proven safe gets the largest tests.
- **SQLite doesn't always agree with itself** on damaged files. Its answer can depend on which way it takes through a file, or on what lies in memory behind a row. [docs/TRUST.md](docs/TRUST.md#where-it-differs-from-sqlite) lists each case in which ours decides differently.
- **32-bit processors are covered too.** The proofs are about 64-bit numbers, and the translated code keeps counting with them. The libraries for 32-bit x86 and ARM pass the same comparisons, on emulated processors.
- **Android's own C library has a bug on 32-bit ARM.** Its `fmaf`, which multiplies and adds with a single rounding, gives a wrong last digit in some halfway cases. The translator's test noticed it. Our library doesn't use this operation, and the translator now has its own version.
- **Our own translator stays.** I searched for a ready one again and tried the best find, the C generator of [irvinebroque/rattle](https://github.com/irvinebroque/rattle). Its answers were right, and its code took 1.35 times SQLite's time where ours took 1.33. But it stopped at one construct of our test program, and it can't build libraries for phones yet. The others lack iOS, 32-bit processors or a licence that suits apps.

### What changes in the plan

The goal is now a package on pub.dev, instead of plain libraries at the end. So each phase from now on adds to the Dart package, and what Phase 15 was to deliver exists already in small. The order of the other phases stays.

### Effort

| | Lines |
|---|---|
| Code | 1,642 |
| Contracts in the code | 336 |
| Specification | 373 |
| Lemmas and proofs | 2,041 |
| Dart package, without tests and example | 480 |

The six new storage crates alone have 2.6 lines of proof for each line of code, after 3.2 in Phase 1. The SQL reader is 775 lines of the code and needs few proofs, since it claims only safety.

## Phase 4: finding rows

Measured on 23 December 2026 on the same Mac. The code now finds a row by its rowid, and rows by the values of an index, without reading the rest of the table. It also reads `CREATE INDEX` statements, and knows which indexes SQLite makes by itself. In the Dart package, that is `table.row(42)` and `table.where({'name': 'Ada'})`, which chooses the index on its own.

| Check | Result |
|---|---|
| Proofs | All crates and test programs are proven. No axioms, and nothing is marked unproved. |
| Planted bugs | 180 of 180 refused, 57 of them new. 12 harmless edits still prove. |
| Same rows as SQLite | 3,646,000 random lookups in 2,723 database files, no wrong answer. 1,060,000 of them are in files without damage. In the others, ours reports the damage in 2% of the lookups, where SQLite still answers. |
| The same on phones | The same lookups through the C library, no wrong answer: in the iOS simulator, in the Android emulator, and in the Linux container with the libraries for Android's three other processors |
| Whole tables again | 21,604 files, read as tables and as indexes from the first entry to the last: no difference in 1,899,862 lines of output |
| Same reading of SQL | The same columns and the same indexes for over 57,000 texts with `CREATE TABLE` and `CREATE INDEX`, on each platform |
| Speed | 0.80 to 0.94 of SQLite's time on the Mac, and 0.83 to 0.93 on Android. Gate 2: met |
| Dart package | 105 tests against SQLite's own shell, which notice all of 39 planted mistakes. 5 tests in the example app, on the iOS simulator and the Android emulator |

### What is proven

- **A search finds a row exactly when a pass through the whole table would.** For a rowid, that is the row with this number. For an index, those are all rows whose values equal the wanted ones, each of them once and none else.
- **This covers** indexes on one or several columns, ascending or descending, with each of SQLite's three collations, and tables `WITHOUT ROWID`. It leaves out partial indexes, which don't have an entry for each row.
- **It always ends and never crashes,** also in files where nothing is in order.

The theorem is `found_rows` in [Meaning.antt](crates/database/lemmas/Meaning.antt). It takes for granted that the file is in order: the index is sorted and has one entry for each row. A search looks at a few pages only, so it can't check that, and neither does SQLite. [docs/TRUST.md](docs/TRUST.md#what-a-search-takes-for-granted) has the details.

### Speed

Processor time against SQLite's prepared statements, both built by clang for arm64. Each run does a million random lookups by rowid, or 300,000 by an index, and reads all values of the rows that it finds. The small file has 1.3 MB and fits into the cache, the large one has 68 MB and doesn't.

| Ours / SQLite | Mac, small | Mac, large | Android, small | Android, large |
|---|---|---|---|---|
| A rowid | 0.59 | 0.83 | 0.60 | 0.80 |
| A rowid that isn't there | 0.55 | 0.82 | 0.56 | 0.80 |
| An integer with an index | 0.85 | 0.94 | 0.92 | 0.95 |
| A text with an index | 0.92 | 0.98 | 0.98 | 0.99 |
| A value that 80 rows have | 0.84 | 0.93 | 0.85 | 0.92 |
| Two values, the second descending | 0.90 | 1.00 | 0.97 | 0.99 |
| A text, in a table `WITHOUT ROWID` | 1.10 | 1.09 | 1.07 | 1.09 |
| **Overall (geometric mean)** | **0.80** | **0.94** | **0.83** | **0.93** |

Median of 9 runs. In the x86-64 container, the same lookups take 0.70 and 0.88 of SQLite's time.

Reading all values of whole tables takes 0.90 of SQLite's time on the Mac and 0.86 on Android, as in Phase 3. Raw records take 1.02 and 1.06, where it was 0.97 and 0.98, since the same code now goes through indexes too.

In Dart, against the package [sqlite3](https://pub.dev/packages/sqlite3) with the same SQLite 3.55.0, for 20,000 lookups in the large file on the Mac:

| | sqlite4 | sqlite3 | Ours / sqlite3 |
|---|---|---|---|
| A rowid | 20 ms | 113 ms | 0.18 |
| An integer with an index | 56 ms | 132 ms | 0.42 |
| A text with an index | 62 ms | 138 ms | 0.45 |
| A text, in a table `WITHOUT ROWID` | 40 ms | 98 ms | 0.41 |

So a row takes 1 µs by its rowid, and 2 to 3 µs by an index. The package `sqlite3` uses a prepared statement for this, which can do much more than ours.

### Worth knowing

- **A gate alone doesn't notice a loss.** During this phase, reading small rows had become up to 23% slower. That was far from the gate of 2, so nothing complained until I timed Phase 3's tables again. Two small functions had got a second caller, and clang then stopped building them into the loops. The source now marks them, which undid the loss and made lookups 13 to 24% faster on the Mac. From now on, each phase repeats the speed tables of all earlier ones.
- **A planted bug showed a gap in a contract.** The C function that begins a search with an index was allowed to say "no such rows" of a damaged index. The code never did, but nothing promised it. Now the contract does.
- **In an index that is out of order, no answer is right.** What SQLite finds then depends on where it looks first, and it can even give rows without the wanted values.
- **Proofs about order are the expensive ones.** In the crate `btree`, searching and going through indexes took 191 lines of code, and 1,668 lines of lemmas and proofs.

### What changes in the plan

Phase 5 gets two steps, because inserting changes the pages that all proofs so far only read. First a new row goes to a page that has room for it. Then pages split.

### Effort

| | Lines, all | New in this phase |
|---|---|---|
| Code | 2,979 | 911 |
| Contracts in the code | 719 | 290 |
| Specification | 996 | 465 |
| Lemmas and proofs | 6,260 | 3,179 |
| Dart package, without tests and example | 799 | 319 |
