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
| C to arm64, and to x86-64 for Android | clang, from Android's NDK or Xcode | Assumed, as in any app with C code |
| C functions around the proven ones | `tools/translate/exports.py`, from the header `sqlite4.h` | Tested |
| Kotlin and Swift around the C functions | `apps/android`, `apps/ios` | Tested |

## Proven

- **No undefined behaviour.** The Rattle code never reads or writes outside its memory, whatever bytes it gets. It never uses memory after freeing it, and never overflows a number.
- **It always ends and never panics,** unless memory or the stack runs out.
- **Reading and writing are right.** Integers and rows are read and written exactly as the specification says, and what was written reads back as the same value.
- **So are the functions behind the C interface.** Each one is proven for all arguments. None of them has conditions that a caller could break without noticing, apart from the duties below.

A proof is only as good as its specification. Ours are the folders `crates/*/specs`, 158 lines without comments, and the contracts in the source. The planted bugs check that the prover refuses wrong code.

## Tested

**That the specification is SQLite's.** Every platform compares two million answers with SQLite 3.55.0. So far that is the Mac, a simulator and an emulator, and no real phone.

**The translator to C.** Rattle's own compiler is the judge, since its x86-64 output is proven:

- A test program prints what each part of the language does with values that are easy to get wrong. Its 65,450 lines have to be the same from Rattle's compiler and from our C.
- The library may only use parts of the language that such a comparison has run. A script checks this, and the translator refuses what it doesn't know.
- 29 mistakes planted in the translator, and 15 around the C library, are all noticed.
- One build stops wherever the C does something that a proof rules out. It runs the same comparisons.

**Threads.** Threads that the app starts give their memory back when they end. The test runs 48,000 of them and would notice if each left 80 bytes. The thread sanitizer finds no race.

## Assumed

- **The tools:** AnTT's checker, Rattle's front end and its definitions, and clang. Rattle is an unmaintained research preview, and its authors advise against production use.
- **Memory pages.** The proofs are about pages of 4 KiB, and many phones have 16 KiB. The library gives memory back only in the pieces that it got from the system, which works with any size. If it ever did otherwise, it would end the program instead of going on.
- **The order of memory accesses between threads.** The proofs use C's rules for `acquire` and `release`, not the stricter ones of x86. The translation keeps the order of each operation, so the proofs also fit arm64.
- **The system** runs the library's cleanup when a thread ends, in the way that it does for C++.

## Duties of the caller

No proof sees the app. `sqlite4.h` lists what it has to keep to:

- Pointers point to as many bytes as their size says, and nobody changes those bytes during a call.
- A row borrows texts and blobs, so they stay in place until the row is cleared, read again or freed.
- Only one thread at a time uses a row.

The Kotlin and Swift code in `apps/` keeps to these duties by itself. It works on copies that no other code can reach, so an app that uses it doesn't have to think about them.

## No promise

- **Running out of memory ends the program.** SQLite reports an error instead.
- **Speed and memory use** are measured, not proven.
- **Files and crashes.** Nothing reads or writes a database file before Phase 3, and crash safety comes with Phase 7.

## Why x86-64 isn't built by Rattle's own compiler

Rattle can put its x86-64 code into a C library, but that doesn't fit Android:

- Its code needs a processor with AVX2. [Android's x86-64](https://developer.android.com/ndk/guides/abis) doesn't include AVX, so such a library could crash on some devices.
- Rattle's proof doesn't cover a library that is joined with C, so nothing would be gained.

So x86-64 for Android takes the same way through C as arm64.
