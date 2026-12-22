"""Checks that the tests of the C library would notice a mistake in its header, its wrappers or its runtime.

A header that doesn't fit the proven functions has to be refused. Any other mistake goes into copies of the files, and
then a run of codec.c has to fail. First run: tools/native.sh calls
"""
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HEADER, EXPORTS, RUNTIME = "capi/sqlite4.h", "translate/exports.py", "translate/runtime.h"
REFUSED = "refused"
ROWS, THREADS, LATE, NULLS = ["read-rows"], ["threads", "12000"], ["late-calls", "12000"], ["nulls"]

# A title, a file, the edit, and either REFUSED or the arguments of codec that have to notice it
MISTAKES = [
    ("a number of the wrong size", HEADER, "size_t size, uint64_t value);", "size_t size, uint32_t value);", REFUSED),
    ("a number of the wrong sign", HEADER, "int64_t sqlite4_row_integer", "uint64_t sqlite4_row_integer", REFUSED),
    ("a real as an integer", HEADER, "sqlite4_row_add_real(sqlite4_row *row, double value)",
     "sqlite4_row_add_real(sqlite4_row *row, int64_t value)", REFUSED),
    ("bytes without their size", HEADER, "bytes, size_t size, uint64_t *value", "bytes, uint64_t *value", REFUSED),
    ("a parameter that the function lacks", HEADER, "sqlite4_row_clear(sqlite4_row *row)",
     "sqlite4_row_clear(sqlite4_row *row, size_t from)", REFUSED),
    ("a result that the function lacks", HEADER, "void sqlite4_row_clear", "bool sqlite4_row_clear", REFUSED),
    ("a function that the crate lacks", HEADER, "void sqlite4_row_clear", "void sqlite4_row_empty", REFUSED),
    ("two parameters that change places", HEADER, "size_t size, size_t wanted);", "size_t wanted, size_t size);", REFUSED),
    ("bytes whose size isn't passed on", EXPORTS, '"{c_name}: `{own}` is NULL")\', size]', '"{c_name}: `{own}` is NULL")\', f"({size} / 2)"]', ROWS),
    ("the size of bytes isn't given back", EXPORTS, 'is NULL") = count;\'', 'is NULL") = 0;\'', ROWS),
    ("NULL for a row isn't noticed", RUNTIME, "if (given == NULL) rt_end(otherwise);", "", ["nulls", "4"]),
    ("NULL for no bytes ends the program", RUNTIME, "given == NULL && size == 0 ? (ptr)1 : ", "", NULLS),
    ("a thread's memory stays behind", RUNTIME, "{ _tlv_atexit(rt_at_thread_end, NULL); }", "{}", THREADS),
    ("a thread leaves 80 bytes behind", RUNTIME, "  rt_will_leave = false;\n  rt_leave_thread();\n",
     "  rt_will_leave = false;\n  rt_leave_thread();\n  static void *volatile lost;\n  memset(lost = malloc(80), 1, 80);\n", THREADS),
    ("a thread that ends can't call again", EXPORTS, "for name in unit.thread_locals.values()]", "for name in []]", LATE),
]


def outcome(mistake):
    """Returns whether the library was refused, and otherwise how the run ended."""
    title, name, old, new, noticed_by = mistake
    with tempfile.TemporaryDirectory() as folder:
        folder = Path(folder)
        shutil.copytree("tools/translate", folder / "translate", ignore=shutil.ignore_patterns("__pycache__"))
        (folder / "capi").mkdir()
        shutil.copy("crates/capi/sqlite4.h", folder / "capi")
        if name:
            text = (folder / name).read_text()
            if text.count(old) != 1:
                raise SystemExit(f"{title}: {name} has {text.count(old)} times: {old}")
            (folder / name).write_text(text.replace(old, new))
        made = subprocess.run([sys.executable, folder / "translate/to_c.py", "build/mir/calls.mir", folder / "it.c",
                               "--exports", folder / "capi/sqlite4.h"], capture_output=True, text=True)
        if made.returncode:
            return REFUSED, made.stderr.strip().splitlines()[-1].split("sqlite4.h: ")[-1]
        flags = ["-I", folder / "capi", "-Wno-sign-compare", "-Wno-unused-function"]
        built = subprocess.run([folder / "translate/cc.sh", "fast", *flags, "-o", folder / "it", "tests/calls/codec.c", folder / "it.c"],
                               capture_output=True, text=True)
        if built.returncode:
            return "not compiled", built.stderr[:300]
        lines = subprocess.run([sys.executable, "tests/codec/cases.py", "read-rows", "planted", "3000"], capture_output=True).stdout
        expected = subprocess.run(["build/sqlite/arm64/codec", "read-rows"], input=lines, capture_output=True).stdout
        ran = subprocess.run([folder / "it", *noticed_by], input=lines, capture_output=True)
        if ran.returncode:
            said = ran.stderr.decode(errors="replace").strip().splitlines()
            return "failed", said[-1] if said else f"it ends with {ran.returncode}"
        return ("failed", "other answers than SQLite's") if noticed_by == ROWS and ran.stdout != expected else ("fine", "")


def main():
    controls = [(f"no mistake: {' '.join(words)}", None, None, None, words) for words in (ROWS, THREADS, LATE, NULLS)]
    with ThreadPoolExecutor(5) as pool:
        results = list(pool.map(outcome, controls + MISTAKES))
    wrong = 0
    for (title, *_, noticed_by), (how, why) in zip(controls + MISTAKES, results):
        wanted = "fine" if title.startswith("no mistake") else REFUSED if noticed_by == REFUSED else "failed"
        wrong += how != wanted
        print(f"  {title}: {how}{f', {why}' if why else ''}{'' if how == wanted else ' -- SHOULD BE ' + wanted}")
    print(f"{len(MISTAKES)} mistakes planted around the C library, {wrong} ended wrongly")
    return wrong > 0


if __name__ == "__main__":
    sys.exit(main())
