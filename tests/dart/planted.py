"""Checks that the tests of the Dart package notice mistakes in its code.

python3 tests/dart/planted.py [DART]. Each case is a copy of the package with an edit in it, whose tests have to fail. One
copy has no edit, and its tests have to pass. First run: tools/package.sh
"""
import os
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

PACKAGE = Path("packages/sqlite4")
SQLITE = Path(os.environ.get("SQLITE3", "build/sqlite/arm64/sqlite3")).resolve()
DATABASE, VALUES, NUMBERS = "lib/src/database.dart", "lib/src/values.dart", "lib/src/numbers.dart"
BINDINGS, DEFAULTS = "lib/src/bindings.dart", "lib/src/defaults.dart"

CASES = [
    # Which rows there are
    ("the first batch only", DATABASE, "_enough = min(4 * _enough, _most);", "_status = Status.done;"),
    ("damage that looks like the end", DATABASE, "return _status == Status.done ? false :", "return _status > 0 ? false :"),
    ("a row that is left out between two batches", DATABASE, "_next = 0;\n      _enough", "_next = _enough == _most ? _shape.width : 0;\n      _enough"),
    ("a missing rowid that throws", DATABASE, "    if (status == Status.done) return null;\n", ""),
    ("the row behind a missing one", DATABASE, "if (status == Status.done) return null;", "if (status == Status.done) status = Status.row;"),
    # What a row has
    ("a default that nobody sees", DATABASE, "return column._default;", "return null;"),
    ("a column of whole numbers in REAL", DATABASE, "Kind.integer when column._affinity == Affinity.real => _values.integer(value).toDouble(),", ""),
    ("the key's columns in the table's order", DATABASE, "hasRowids ? const [] : _indexes.single.columns;", "const [];"),
    ("a rowid where there is none", DATABASE, "_shape.hasRowids ? _values.integer(_start) :", "_shape.width > 0 ? _values.integer(_start) :"),
    # Which rows a search finds
    ("only one of several values counts", DATABASE, "wanted.every((it) =>", "wanted.any((it) =>"),
    ("only the values that the index has count", DATABASE, "wanted.removeWhere(key.contains);", "wanted.clear();"),
    ("a default that no search finds", DATABASE, "Value.of(column._default, Affinity.blob, _shape.encoding)", "Value.of(null, Affinity.blob, _shape.encoding)"),
    ("an index with another collation", DATABASE, "next < 0 || collation != columns[place]._collation", "next < 0"),
    ("NOCASE in UTF-16 by an index", DATABASE, "encoding == .utf8 ? Collation.rTrim : Collation.binary", "Collation.rTrim"),
    ("a DESC in an old file", DATABASE, "database._number(2) >= 4", "database._number(2) >= 0"),
    ("a DESC that nobody heeds", DATABASE, "database._number(2) >= 4", "database._number(2) >= 5"),
    ("the wrong index of a UNIQUE", DATABASE, "${roots.length + 1}", "${roots.length + 2}"),
    ("no index at all", DATABASE, "if (key.length > best.$2.length)", "if (key.length > 99)"),
    ("a partial index", DATABASE, "if (columnsAddIndex(native, utf8.encode(other.sql))) roots.add(other.root);",
     "if (columnsAddIndex(native, utf8.encode(other.sql.split(' WHERE').first))) roots.add(other.root);"),
    ("the index of another table", DATABASE, "other.type == 'index' && _folded(other.table) == _folded(entry.name)", "other.type == 'index'"),
    ("a rowid that isn't whole", DATABASE, "rowid == null ? const .empty() :", "rowid == null ? rows :"),
    ("NaN as a value", DATABASE, "value is double && value.isNaN", "value is double && value > 1e308 && value.isNaN"),
    ("a virtual column", DATABASE, "if (column._isVirtual) throw UnsupportedError(column._isMissing);", ""),
    ("a collation that nobody knows", DATABASE, "value.isText && column._collation > Collation.rTrim", "value.isText && column._collation > 9"),
    # What equals what
    ("a text that stays one", VALUES, "affinity >= Affinity.numeric => numberIn(text) ?? text", "affinity > 99 => text"),
    ("a number that stays one", VALUES, "final int number when affinity == Affinity.text => '$number',", ""),
    ("a double that stays one", VALUES, "final double number when affinity == Affinity.text => textOf(number),", ""),
    ("a blob that is no copy", VALUES, "final Uint8List blob => ._(Kind.blob, 0, .fromList(blob)),", "final Uint8List blob => ._(Kind.blob, 0, blob),"),
    ("a blob that equals a text", VALUES, "final kind => kind == other._kind && _isSame", "final _ => _isSame"),
    ("only the letter A", VALUES, "letter >= 0x41 && letter <= 0x5a", "letter == 0x41"),
    ("letters behind a zero", VALUES, "    if (one[i] == 0) return true;\n", ""),
    ("spaces that count", VALUES, "text[end - 1] == 0x20", "text[end - 1] == 0x09"),
    ("lengths that don't count", VALUES, "  if (one.length != other.length) return false;\n  for (var i = 0; i < one.length; i++) {\n    if (_small",
     "  for (var i = 0; i < one.length && i < other.length; i++) {\n    if (_small"),
    ("a long text's size", VALUES, "(kind == Kind.text ? 13 : 12) + 2 *", "(kind == Kind.text ? 13 : 12) + 1 *"),
    ("a long header's size", VALUES, "if (size.length > 1) size = _varint(types.length + size.length);", ""),
    ("a text with its bytes in the wrong order", VALUES, "text.codeUnitAt(i), order)", "text.codeUnitAt(i), Endian.little)"),
    ("an integer that is rounded", NUMBERS, "integer.toDouble() == real && real < -smallest.toDouble() && real.toInt() == integer", "integer.toDouble() == real"),
    ("the largest integer as a double", NUMBERS, "real < -smallest.toDouble() && real.toInt() == integer", "real.toInt() == integer"),
    ("a text that only starts with a number", NUMBERS, r"[ \t\n\v\f\r]*$');", r"');"),
]


def attempt(folder, case, dart):
    """Runs the tests of a copy. Returns whether they pass, and what they said."""
    copy = Path(folder) / "package"
    shutil.copytree(PACKAGE, copy, ignore=shutil.ignore_patterns("example", "build", "android", "ios", "ios_simulator"))
    if case:
        _, name, old, new = case
        file = copy / name
        text = file.read_text()
        if text.count(old) != 1:
            return None, f"the code has {text.count(old)} times: {old}"
        file.write_text(text.replace(old, new))
    done = subprocess.run([dart, "test", "--no-color", "-j", "2"], cwd=copy, env=os.environ | {"SQLITE3": str(SQLITE), "SEEDS": "40"},
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=600)
    return done.returncode == 0, done.stdout


def main():
    dart = sys.argv[1] if len(sys.argv) > 1 else "dart"
    failures = 0

    def run(case):
        with tempfile.TemporaryDirectory() as folder:
            return attempt(folder, case, dart)

    with ThreadPoolExecutor(5) as pool:
        for case, (passes, said) in zip([None, *CASES], pool.map(run, [None, *CASES])):
            title = case[0] if case else "no mistake"
            is_right = passes is (case is None)
            # A mistake that doesn't compile says nothing about the tests.
            if case and "Error: " in said and "loading" in said:
                is_right = False
            failures += not is_right
            print(f"{'ok' if is_right else 'WRONG'}: {title}", flush=True)
            if not is_right:
                print("\n".join(said.splitlines()[-25:]))
    print(f"{len(CASES)} mistakes planted, {failures} ended wrongly")
    sys.exit(failures > 0)


if __name__ == "__main__":
    main()
