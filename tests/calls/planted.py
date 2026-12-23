"""Checks that the tests of the C library would notice a mistake in its header, its wrappers or its runtime.

A header that doesn't fit the proven functions has to be refused. Any other mistake goes into copies of the files, and
then a run of this folder's program has to fail. First run: tools/native.sh calls
"""
import resource
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HEADER, EXPORTS, RUNTIME = "capi/sqlite4.h", "translate/exports.py", "translate/runtime.h"
REFUSED = "refused"
ROWS, THREADS, LATE, NULLS = ["read-rows"], ["threads", "12000"], ["late-calls", "12000"], ["nulls"]
TABLES, BESIDE = ["values", "5", "3000"], ["show", "5", "300"]
OPEN_THREADS = ["threads", "12000", "DATABASE"]
LOOKUPS = ["lookups", "5", "3000", "1000"]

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
    ("the size of bytes isn't given back", EXPORTS, 'is NULL")) = (size_t)rt_count;\'', 'is NULL")) = 0;\'', ROWS),
    ("an odd address for no numbers", EXPORTS, "PTR(rt_nothing)", "PTR(rt_nothing + 1)", TABLES),
    ("NULL for a row isn't noticed", RUNTIME, "if (given == PTR(NULL)) rt_end(otherwise);", "", ["nulls", "4"]),
    ("NULL for no bytes ends the program", RUNTIME, "given == PTR(NULL) && size == 0 ? (ptr)1 : ", "", NULLS),
    ("a thread's memory stays behind", RUNTIME, "{ _tlv_atexit(rt_at_thread_end, NULL); }", "{}", THREADS),
    ("a thread leaves 80 bytes behind", RUNTIME, "  rt_will_leave = false;\n  rt_leave_thread();\n",
     "  rt_will_leave = false;\n  rt_leave_thread();\n  static void *volatile lost;\n  memset(lost = malloc(80), 1, 80);\n", THREADS),
    ("a thread that ends can't call again", EXPORTS, "for name in unit.thread_locals.values()]", "for name in []]", LATE),
    ("the size of a path isn't called so", HEADER, "path, size_t path_size,", "path, size_t length,", REFUSED),
    ("a status that isn't returned", HEADER, "size_t path_size,\n  uint32_t *status);", "size_t path_size);", REFUSED),
    ("rows that are read without a database", HEADER, "sqlite4_rows *rows, sqlite4_database *database, size_t enough", "sqlite4_rows *rows, size_t enough", REFUSED),
    ("options of another size", HEADER, "uint32_t sqlite4_columns_options", "uint64_t sqlite4_columns_options", REFUSED),
    ("the size of the orders isn't called so", HEADER, "orders, size_t orders_size);", "orders, size_t count);", REFUSED),
    ("a rowid without a sign", HEADER, "sqlite4_database *database, int64_t rowid);", "sqlite4_database *database, uint64_t rowid);", REFUSED),
    ("an index and its table that change places", HEADER, "uint32_t index,\n  uint32_t table, size_t columns", "uint32_t table,\n  uint32_t index, size_t columns", REFUSED),
    ("a row that is read, but may not be changed", HEADER, "sqlite4_row_read(sqlite4_row *row", "sqlite4_row_read(const sqlite4_row *row", REFUSED),
    ("a row in place of rows", HEADER, "sqlite4_rows_free(sqlite4_rows *", "sqlite4_rows_free(sqlite4_row *", REFUSED),
    ("a result that is never NULL, it says", HEADER, "sqlite4_rows *SQLITE4_NULLABLE sqlite4_rows_found", "sqlite4_rows *sqlite4_rows_found", REFUSED),
    ("bytes in place of numbers", HEADER, "const int64_t *sqlite4_columns_indexes", "const uint8_t *sqlite4_columns_indexes", REFUSED),
    ("a search whose answer is lost", HEADER, "uint32_t sqlite4_rows_equal", "void sqlite4_rows_equal", REFUSED),
    ("indexes without their number", HEADER, "sqlite4_columns_indexes(const sqlite4_columns *columns, size_t *count);", "sqlite4_columns_indexes(const sqlite4_columns *columns);", REFUSED),
    ("a comparison that ends too early", RUNTIME, "int order = memcmp(REAL(a), REAL(b), size);", "int order = memcmp(REAL(a), REAL(b), size - (size > 3));", LOOKUPS),
    ("a read that begins at another place", RUNTIME, "rt_result(pread((int)file, REAL((ptr)to), rt_at_most(size), offset))",
     "rt_result(pread((int)file, REAL((ptr)to), rt_at_most(size), offset & 0xffff))", TABLES),
    ("the size of a file in the wrong place", RUNTIME, "PUT(i64, (ptr)to + 48, (i64)it.st_size);", "PUT(i64, (ptr)to + 56, (i64)it.st_size);", TABLES),
    ("an error that looks like success", RUNTIME, "  if (result >= 0) return result;\n#ifdef", "  if (result >= -1) return result + (result < 0);\n#ifdef", BESIDE),
    ("a link that leads nowhere", RUNTIME, "return rt_result(readlink(", "return rt_result(0 * readlink(", BESIDE),
    ("another number for a missing file", RUNTIME, "errno < 35 && errno != EDEADLK", "errno < 2", TABLES),
    ("a file that stays open", RUNTIME, "return rt_result(close((int)file));", "(void)file; return 0;", OPEN_THREADS),
]


SQLITE = "build/sqlite/arm64"


def few_files():
    """A program that never closes its files soon reaches this limit."""
    resource.setrlimit(resource.RLIMIT_NOFILE, (256, resource.getrlimit(resource.RLIMIT_NOFILE)[1]))


def run(program, words, databases):
    """How this folder's program ends, and what is wrong with it."""
    if words == BESIDE:
        ran = subprocess.run([sys.executable, "-I", "tests/tables/beside.py", program, f"{SQLITE}/tables", f"{SQLITE}/sqlite3", *words],
                             capture_output=True, text=True)
        return ("failed", (ran.stdout + ran.stderr).strip().splitlines()[-1]) if ran.returncode else ("fine", "")
    lines = expected = b""
    if words == ROWS:
        lines = subprocess.run([sys.executable, "tests/codec/cases.py", *words, "planted", "3000"], capture_output=True).stdout
        expected = subprocess.run([f"{SQLITE}/codec", *words], input=lines, capture_output=True).stdout
    if words in (TABLES, LOOKUPS):
        if words == LOOKUPS:  # Only whole files have the same answers in each case.
            databases = [name for it in databases if (it.parent / f"{it.name}.keys").exists() for name in (it, f"{it}.keys")]
        words = [*words, *databases]
        expected = subprocess.run([f"{SQLITE}/tables", *words], capture_output=True).stdout
    words = [str(databases[0]) if word == "DATABASE" else word for word in words]
    ran = subprocess.run([program, *words], input=lines, capture_output=True, preexec_fn=few_files)
    if ran.returncode:
        said = ran.stderr.decode(errors="replace").strip().splitlines()
        return "failed", said[-1] if said else f"it ends with {ran.returncode}"
    return ("failed", "other answers than SQLite's") if expected and ran.stdout != expected else ("fine", "")


def outcome(mistake, databases):
    """Returns whether the library was refused, and otherwise how the run ended."""
    title, name, old, new, noticed_by = mistake
    with tempfile.TemporaryDirectory() as folder:
        folder = Path(folder)
        shutil.copytree("tools/translate", folder / "translate", ignore=shutil.ignore_patterns("__pycache__"))
        (folder / "capi/src").mkdir(parents=True)
        shutil.copy("crates/capi/sqlite4.h", folder / "capi")
        shutil.copy("crates/capi/src/lib.rt", folder / "capi/src")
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
        built = subprocess.run([folder / "translate/cc.sh", "fast", *flags, "-o", folder / "it", "tests/calls/codec.c",
                                "tests/calls/tables.c", folder / "it.c"], capture_output=True, text=True)
        if built.returncode:
            return "not compiled", built.stderr[:300]
        return run(folder / "it", noticed_by, databases)


def main():
    controls = [(f"no mistake: {' '.join(words)}", None, None, None, words)
                for words in (ROWS, THREADS, LATE, NULLS, TABLES, LOOKUPS, BESIDE, OPEN_THREADS)]
    with tempfile.TemporaryDirectory() as folder, ThreadPoolExecutor(5) as pool:
        subprocess.run([sys.executable, "-I", "tests/tables/databases.py", "made", folder, "planted", "1024", f"{SQLITE}/sqlite3"], check=True)
        databases = sorted(Path(folder).glob("*.db"))
        whole = [it for it in databases if "damaged" not in it.name]
        for it in whole:
            subprocess.run([f"{SQLITE}/tables", "keys", it, f"{it}.keys", "1000", "1"], check=True)
        results = list(pool.map(lambda it: outcome(it, whole + databases), controls + MISTAKES))
    wrong = 0
    for (title, *_, noticed_by), (how, why) in zip(controls + MISTAKES, results):
        wanted = "fine" if title.startswith("no mistake") else REFUSED if noticed_by == REFUSED else "failed"
        wrong += how != wanted
        print(f"  {title}: {how}{f', {why}' if why else ''}{'' if how == wanted else ' -- SHOULD BE ' + wanted}")
    print(f"{len(MISTAKES)} mistakes planted around the C library, {wrong} ended wrongly")
    return wrong > 0


if __name__ == "__main__":
    sys.exit(main())
