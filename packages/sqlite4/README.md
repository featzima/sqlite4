# sqlite4

The SQLite library, rewritten in [Rattle](https://github.com/anthropics/rattle), Anthropic's programming language for code with formal proofs. It works with ordinary SQLite database files on Android and iOS. No code comes from SQLite itself: all of it is written anew, and what reads the files is proven to give the right rows.

**This is an early preview, and the rewrite has only begun.** It reads tables, and finds rows by their number or by an index. It can't write yet, and it doesn't run SQL yet. Rattle itself is a research preview, so don't use this for anything important. This package has no connection to the SQLite project.

```dart
import 'package:sqlite4/sqlite4.dart';

final database = Database.open('/path/to/contacts.db');
for (final {'name': name as String, 'age': age as int?} in database.table('person').rows) {
  print('$name is ${age ?? 'of unknown age'}');
}
final [ada] = database.table('person').where({'name': 'Ada', 'age': 36}).toList();
database.close();
```

## What you get

- **`Database.open(path)`** opens a file, or throws a `DatabaseException` whose `problem` says why it can't.
- **`database.tables`** and **`database.table(name)`** give the tables, with their columns, types and keys.
- **`table.rows`** gives the rows one after the other. A large table never fills the memory.
- **`table.row(rowid)`** gives the row with this number, or `null`.
- **`table.where({'name': 'Ada'})`** gives the rows that have these values. If the table has an index that starts with some of these columns, it only reads a few pages of the file. Otherwise it goes through the whole table. Values are equal if SQL's `column = value` says so, and `null` finds the rows with NULL.
- **`SqlRow`** is a `Map<String, Object?>`, so patterns can take it apart. `row.rowid` is the row's number.

| SQLite | Dart |
|---|---|
| INTEGER | `int` |
| REAL | `double` |
| TEXT, in UTF-8 or UTF-16 | `String` |
| BLOB | `Uint8List` |
| NULL | `null` |

Rows don't need the database any more, so another isolate can read a large table for your app:

```dart
final rows = await Isolate.run(() {
  final database = Database.open(path);
  try {
    return database.table('person').rows.toList();
  } finally {
    database.close();
  }
});
```

## What it can't do yet

- **Write, or run SQL.** Both are planned.
- **Read a database that something else is changing.** It also refuses a file with a write-ahead log or an unfinished journal beside it. If another library has the database open, close it there first.
- **Look for ranges, or sort.** `where` only finds rows with equal values.
- **Read virtual tables, views and some generated columns:** those that aren't `STORED`. All of these throw an `UnsupportedError`.
- **Use every index.** Partial indexes and those on expressions are left out, and so are all but the primary key of a table made `WITHOUT ROWID`. In a UTF-16 database, only columns with the usual collation are looked up by an index. In all of these cases `where` gives the same rows, but takes longer.
- **Skip what you don't need.** It always reads whole rows. If your rows have large blobs, SQLite is faster when you want only the other columns.

## Platforms

The package has a library ready for each of these, so your app needs no other setup:

| | |
|---|---|
| Android 7 and later | arm64, armv7, x86-64, x86 |
| iOS devices | arm64 |
| iOS simulators | arm64, x86-64 |

It also works on macOS and Linux, where clang compiles it while your app is built. To compile it yourself for phones too, add this to your app's `pubspec.yaml`:

```yaml
hooks:
  user_defines:
    sqlite4:
      compile: true
```

## How far you can trust it

- **Proven:** for any file, even a damaged one, the reading code never touches memory that isn't its own, always comes to an end, and gives exactly the rows that a short specification of SQLite's file format defines. A search finds exactly those rows that a pass over the whole table or index would find, if that is in order. A damaged file gives the rows before the damage, and then an exception. If only an index is damaged, a search by it may miss rows, as in SQLite.
- **Tested against SQLite 3.55.0:** the specification itself, the reading of `CREATE TABLE` and `CREATE INDEX` statements, the translation from proven code to C, and the Dart code, which chooses the index and compares other columns.
- **Assumed:** that Rattle's own tools and your C compiler are right.

This package has no connection to the SQLite project.
