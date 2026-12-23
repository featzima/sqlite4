/// Reads whole tables with the package sqlite4 and with the package sqlite3, and then looks up rows. Compares the time.
///
/// dart run bin/main.dart TABLES LOOKUPS. Both ask for each value of each row by the column's place. TABLES is the database
/// that bench/phase3.py makes, and LOOKUPS one of those of bench/phase4.py.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart' as sqlite3;
import 'package:sqlite4/sqlite4.dart' as sqlite4;

int weight(Object? value) => switch (value) {
  final int number => number & 0xff,
  final double number => number.isNegative ? 1 : 2,
  final String text => text.length,
  final Uint8List bytes => bytes.length,
  _ => 3,
};

int ofOurs(Iterable<sqlite4.SqlRow> rows) {
  var sum = 0;
  for (final row in rows) {
    for (var i = 0; i < row.length; i++) {
      sum += weight(row.at(i));
    }
  }
  return sum;
}

int ofTheirs(sqlite3.IteratingCursor rows) {
  var sum = 0;
  while (rows.moveNext()) {
    final row = rows.current;
    for (var i = 0; i < row.length; i++) {
      sum += weight(row.columnAt(i));
    }
  }
  return sum;
}

/// The median of many runs, in milliseconds.
double median(List<int> times) => (times..sort())[times.length ~/ 2] / 1000;

/// Times both, which have to give the same sum.
void compare(String name, int Function() ours, int Function() theirs) {
  final our = <int>[], their = <int>[];
  for (var run = 0; run < 25; run++) {
    final watch = Stopwatch()..start();
    final a = ours();
    final first = watch.elapsedMicroseconds;
    final b = theirs();
    if (a != b) throw StateError('$name: $a and $b');
    // The first runs are slower, since Dart compiles the code while it runs.
    if (run >= 5) {
      our.add(first);
      their.add(watch.elapsedMicroseconds - first);
    }
  }
  final (x, y) = (median(our), median(their));
  print('| $name | ${x.toStringAsFixed(1)} | ${y.toStringAsFixed(1)} | ${(x / y).toStringAsFixed(2)} |');
}

void tables(String path) {
  print('\n| Table | Ours, ms | sqlite3, ms | Ours / sqlite3 |');
  print('|---|---|---|---|');
  for (final table in ['person', 'entry', 'number', 'photo']) {
    compare(
      table,
      () {
        final database = sqlite4.Database.open(path);
        final sum = ofOurs(database.table(table).rows);
        database.close();
        return sum;
      },
      () {
        final database = sqlite3.sqlite3.open(path, mode: .readOnly);
        final statement = database.prepare('SELECT * FROM $table');
        final sum = ofTheirs(statement.selectCursor());
        statement.close();
        database.close();
        return sum;
      },
    );
  }
}

/// 20,000 lookups of rows that are there, in a database that stays open.
void lookups(String path) {
  final ours = sqlite4.Database.open(path);
  final theirs = sqlite3.sqlite3.open(path, mode: .readOnly);
  final random = Random(4);
  print('\n| 20,000 times by | Ours, ms | sqlite3, ms | Ours / sqlite3 |');
  print('|---|---|---|---|');
  for (final (table, column, title) in [
    ('person', 'id', 'the rowid'),
    ('person', 'joined', 'an integer with an index'),
    ('person', 'name', 'a text with an index'),
    ('word', 'word', 'a text, in a table WITHOUT ROWID'),
  ]) {
    final all = theirs.select('SELECT $column FROM $table').rows;
    final keys = [for (var i = 0; i < 20000; i++) all[random.nextInt(all.length)].single];
    final our = ours.table(table);
    final their = theirs.prepare('SELECT * FROM $table WHERE $column = ?');
    compare(
      title,
      () {
        var sum = 0;
        for (final key in keys) {
          sum += column == 'id' ? ofOurs([our.row(key as int)!]) : ofOurs(our.where({column: key}));
        }
        return sum;
      },
      () {
        var sum = 0;
        for (final key in keys) {
          sum += ofTheirs(their.selectCursor([key]));
        }
        return sum;
      },
    );
    their.close();
  }
  ours.close();
  theirs.close();
}

void main(List<String> arguments) {
  final [forTables, forLookups] = arguments;
  print('SQLite ${sqlite3.sqlite3.version.libVersion}');
  tables(forTables);
  lookups(forLookups);
}
