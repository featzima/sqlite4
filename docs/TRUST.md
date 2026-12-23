# What is proven, tested and assumed

This page says how far you can trust the library in an app, step by step from the source to the phone. `RESULTS.md` has the numbers behind each test.

**In short:** the intermediate code that the library is made from is proven right. The last steps, which turn it into an Android or iOS library, are tested but not proven.

## From source to phone

| Step | Done by | Status |
|---|---|---|
| Source to intermediate code (MIR) | Rattle's front end | Assumed. It has known bugs, so every phase also compares answers with SQLite. |
| Intermediate code against the contracts | Rattle's prover, which checks every proof with AnTT | **Proven** |
| Intermediate code to an x86-64 Linux program | Rattle's compiler | **Proven**, down to the machine code. The comparison in Docker uses it, but phones can't. |
| Intermediate code to C | `tools/translate`, written for this project | Tested |
| C to each phone's processor | clang, from Android's NDK or Xcode | Assumed, as in any app with C code |
| C functions around the proven ones | `tools/translate/exports.py`, from the header `sqlite4.h` | Tested. It refuses a header that doesn't fit the types of the proven functions. |
| Dart around the C functions | `packages/sqlite4` | Tested |

## Proven

- **No undefined behaviour.** The Rattle code never reads or writes outside its memory, whatever bytes it gets. It never uses memory after freeing it, and never overflows a number.
- **It always ends and never panics,** unless memory or the stack runs out.
- **Reading and writing integers and rows is right.** Both follow the specification exactly, and what was written reads back as the same value.
- **Reading a table is right.** For any file, even a damaged one, the code gives exactly the rows that the specification defines, in the right order. Then it says whether that was the end of the table or damage.
- **Finding rows is right.** A search for a rowid finds a row exactly if the table has one with this number. A search by an index gives exactly those rows that a pass through the whole table would keep, each of them once. The next section says what this takes for granted.
- **So are the functions behind the C interface.** Each one is proven for all arguments. None of them has conditions that a caller could break without noticing, apart from the duties below.

A proof is only as good as its specification. Ours are the folders `crates/*/specs`, 996 lines without comments, and the contracts in the source. The planted bugs check that the prover refuses wrong code.

### What a search takes for granted

A search looks at a few pages only. That is why it's fast, and also why it can't know whether the rest of the file is in order. So its proof is about files that are: the pages of the table are whole and its rowids ascend, and the index is whole, is sorted the way that it says, and has one entry for each row. SQLite keeps all of its files like this, and its `PRAGMA integrity_check` looks for the same things. A partial index is the exception, since it leaves rows out. The Dart package doesn't use those. `crates/database/lemmas/Meaning.antt` has the theorem.

For any other file, a search is still safe and still comes to an end, but the proof says nothing about its answer. Like SQLite, it then misses rows that the index lacks, without noticing. If it comes across a page that makes no sense, it says that the file is damaged. Only tests check that.

### What the proof about files means

A proof can't know what is in a file, only what the system answered. So the claim is about every content that fits those answers. If the system tells the truth and nobody writes to the file meanwhile, then the file's real content is one of them, which is proven too (`crates/vfs/lemmas/Honest.antt`). It means nothing if something else changes the file during the read.

These parts are proven safe and always come to an end, but whether their answers are right is only tested:

- **Opening a database by its path,** with the check for a journal or a log beside it (`crates/vfs/src/path.rt`, `crates/database/src/path.rt`)
- **Reading `CREATE TABLE` and `CREATE INDEX` statements** (`crates/sql_parse`), which also tells which indexes a table has

Asking the system for a file may take forever, for example with a file that is a pipe. So "always ends" is about everything except the system's own calls.

## Tested

**That the specification is SQLite's.** Every platform compares its answers with SQLite 3.55.0: two million about integers and rows, the tables of thousands of databases, of which most are damaged, and 3.6 million searches, a million of them in files without damage. The SQL reader is compared on over a million texts, and each platform compares what 57,000 `CREATE` statements say about columns and indexes. Both include all statements in SQLite's own tests.

**Which platforms.** The Mac, the iOS simulator and the Android emulator, all with this Mac's arm64 processor. The Android libraries for x86-64, 32-bit x86 and 32-bit ARM run in a Linux container, on emulated processors. On GitHub, the example app also runs in the x86-64 emulator of Android 7, in that of Android 16 with pages of 16 KiB, and in the iOS simulators of Macs with either processor. No real phone so far.

**The translator to C.** Rattle's own compiler is the judge, since its x86-64 output is proven:

- A test program prints what each part of the language does with values that are easy to get wrong. Its 65,450 lines have to be the same from Rattle's compiler and from our C, on the Mac and as Android's code for x86-64, 32-bit x86 and 32-bit ARM.
- The library may only use parts of the language that such a comparison has run. A script checks this, and the translator refuses what it doesn't know.
- 29 mistakes planted in the translator, and 36 around the C library, are all noticed.
- One build stops wherever the C does something that a proof rules out. It runs the same comparisons.

**The Dart code.** It reads random databases and has to give the same values as SQLite's own shell, in each text encoding and with columns that were added later. It also chooses the index for a search, turns the wanted values into those that the columns would hold, and compares the columns that no index covers. So the tests search in random tables with random indexes, and have to find the same rows as SQL's `WHERE`. 39 mistakes planted in this code are all noticed.

**Threads.** Threads that the app starts give their memory back when they end. The test runs 48,000 of them and would notice if each left 80 bytes. On 32-bit ARM it can only notice large leaks, because the emulator itself keeps over 20 KB for each thread. The thread sanitizer finds no race.

## Assumed

- **The tools:** AnTT's checker, Rattle's front end and its definitions, and clang. Rattle is an unmaintained research preview, and its authors advise against production use.
- **Memory pages.** The proofs are about pages of 4 KiB, and many phones have 16 KiB. The library gives memory back only in the pieces that it got from the system, which works with any size. If it ever did otherwise, it would end the program instead of going on.
- **32-bit processors.** The proofs are about 64-bit numbers. The translated code keeps counting with them everywhere, and only shortens an address at the moment when it uses it.
- **The order of memory accesses between threads.** The proofs use C's rules for `acquire` and `release`, not the stricter ones of x86. The translation keeps the order of each operation, so the proofs also fit arm64.
- **The system** runs the library's cleanup when a thread ends, in the way that it does for C++.

## Duties of the caller

No proof sees the app. `sqlite4.h` lists what it has to keep to:

- Pointers point to as many bytes as their size says, and nobody changes those bytes during a call.
- A row borrows texts and blobs, so they stay in place until the row is cleared, read again or freed.
- Only one thread at a time uses a row, a database or what was read from it.
- Nothing writes to a database file while it is open here.

The Dart package keeps to all but the last one by itself, and so does the Kotlin and Swift code in `apps/`. They work on copies that no other code can reach.

## No promise

- **Running out of memory ends the program.** SQLite reports an error instead.
- **Speed and memory use** are measured, not proven.
- **Writing files.** Nothing writes to a database file yet. Crash safety comes with Phase 7.

## Where it differs from SQLite

All of these are on purpose. The third and the fourth can matter in practice.

- **A search in a damaged file** may be refused here where SQLite gives an answer. A comparison of two values can be decided before all of a damaged entry was read. SQLite then doesn't look at the rest, and ours does. This happened in about 2 of 100 searches in files with damage, and never in a file that passes SQLite's own integrity check.
- **`NOCASE` and `RTRIM` in UTF-16 databases.** SQLite turns the texts into UTF-8 before it compares them by these two. The C functions here compare the bytes as they are, so for such an index the caller has to know better. The Dart package does, and doesn't use it.
- **It reads whole rows.** SQLite reads a row only as far as the wanted columns reach. So it's faster if large blobs come last and nobody wants them, and it doesn't notice damage in parts that it skips.
- **It refuses a database with a write-ahead log or an unfinished journal beside it.** SQLite would read the log or take back the change.
- **A row that ends inside the first number of its header** is damaged here. SQLite goes on with the bytes behind the row, so its answer depends on what lies there.
- **A cell that runs into the bytes reserved at the end of a page** is damaged here. SQLite has two opinions on that, depending on how it gets there.
- **A row whose header is longer than 98,307 bytes** is read here and is damaged for SQLite, which never writes such rows.
- **A row that claims to be longer than SQLite's limit** is damaged here. SQLite says "string or blob too big".
- **A default such as `(5 IS NULL)`** counts as an expression here, and SQLite works it out while it reads the statement.
- **A default that is a real number in a `TEXT` column** can differ in its 17th digit in the Dart package, where SQLite's own digit isn't exact.

## Why x86-64 isn't built by Rattle's own compiler

Rattle can put its x86-64 code into a C library, but that doesn't fit Android:

- Its code needs a processor with AVX2. [Android's x86-64](https://developer.android.com/ndk/guides/abis) doesn't include AVX, so such a library could crash on some devices.
- Rattle's proof doesn't cover a library that is joined with C, so nothing would be gained.

So x86-64 for Android takes the same way through C as arm64.
