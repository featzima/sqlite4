/// Reads whole tables of a database with the package sqlite4 and with the package sqlite3, and compares the time.
///
/// dart run bin/main.dart DATABASE. Both ask for each value of each row by the column's place. The database is the one that
/// bench/phase3.py makes.
library;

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

int ours(String path, String table) {
  final database = sqlite4.Database.open(path);
  var sum = 0;
  for (final row in database.table(table).rows) {
    for (var i = 0; i < row.length; i++) {
      sum += weight(row.at(i));
    }
  }
  database.close();
  return sum;
}

int theirs(String path, String table) {
  final database = sqlite3.sqlite3.open(path, mode: .readOnly);
  final statement = database.prepare('SELECT * FROM $table');
  var sum = 0;
  final rows = statement.selectCursor();
  while (rows.moveNext()) {
    final row = rows.current;
    for (var i = 0; i < row.length; i++) {
      sum += weight(row.columnAt(i));
    }
  }
  statement.close();
  database.close();
  return sum;
}

/// The median of many runs, in milliseconds.
double median(List<int> times) => (times..sort())[times.length ~/ 2] / 1000;

void main(List<String> arguments) {
  final path = arguments.single;
  print('SQLite ${sqlite3.sqlite3.version.libVersion}\n');
  print('| Table | Ours, ms | sqlite3, ms | Ours / sqlite3 |');
  print('|---|---|---|---|');
  for (final table in ['person', 'entry', 'number', 'photo']) {
    final our = <int>[], their = <int>[];
    for (var run = 0; run < 25; run++) {
      final watch = Stopwatch()..start();
      final a = ours(path, table);
      final first = watch.elapsedMicroseconds;
      final b = theirs(path, table);
      if (a != b) throw StateError('$table: $a and $b');
      // The first runs are slower, since Dart compiles the code while it runs.
      if (run >= 5) {
        our.add(first);
        their.add(watch.elapsedMicroseconds - first);
      }
    }
    final (x, y) = (median(our), median(their));
    print('| $table | ${x.toStringAsFixed(1)} | ${y.toStringAsFixed(1)} | ${(x / y).toStringAsFixed(2)} |');
  }
}
