/// Compares what the package reads with what SQLite reads, on random databases.
library;

import 'dart:io';
import 'dart:math';

import 'package:sqlite4/sqlite4.dart';
import 'package:test/test.dart';

import 'sqlite.dart';

const names = ['id', 'name', 'Größe', 'a b', 'a"b', 'order', 'x\'y', 'z', 'Name2', 'value', '[k]', '数'];
const types = [
  ...[
    'INTEGER',
    'INT',
    'TEXT',
    'BLOB',
    'REAL',
    'NUMERIC',
    '',
    'VARCHAR(20)',
    'DOUBLE',
    'DECIMAL(10,2)',
    'BOOLEAN',
    'ANY',
  ],
];
const literals = [
  ...['0', '1', '-1', '127', '-129', '40000', '8388608', '2147483648', '-140737488355329', '9223372036854775807'],
  ...['-9223372036854775808', '1.5', '-0.0', '2.0', '1e300', '-1.25e-7', '9e999', '123456789012345678.0', '0.1'],
  ...[
    "''",
    "'a'",
    "'it''s'",
    "'Größe 数 😀'",
    "' 12 '",
    "'1e2'",
    "'0x10'",
    "'12abc'",
    "'-7.50'",
    "'9223372036854775808'",
  ],
  ...[
    "x''",
    "x'00ff'",
    "x'c3'",
    "CAST(x'c328' AS TEXT)",
    'NULL',
    'NULL',
    'NULL',
    'zeroblob(3000)',
    "hex(zeroblob(4000))",
  ],
];
const defaults = [
  ...['0', '-1', '+7', '007', '9223372036854775807', '9223372036854775808', '-9223372036854775808', '0x10', '-0x10'],
  ...[
    '0xFFFFFFFFFFFFFFFF',
    '-0xFFFFFFFFFFFFFFFF',
    '-0x8000000000000000',
    '1_000',
    '1.50',
    '-1.50e2',
    '.5',
    '5.',
    '1e30',
  ],
  ...[
    "'text'",
    "'it''s'",
    "''",
    "' 12 '",
    "'1e2'",
    "'-7.50'",
    "'0x10'",
    "'12abc'",
    "'9223372036854775808'",
    "' '",
    "'.'",
  ],
  ...[
    "x'00FF'",
    "x''",
    'NULL',
    'TRUE',
    'false',
    'word',
    '"quoted"',
    "(-5)",
    "((2.0))",
    "('a')",
    "(+3)",
    "'1e400'",
    "'+5'",
  ],
];

void main() {
  for (var seed = 0; seed < 60; seed++) {
    test('database $seed', () => _compare(Random(seed)));
  }
}

void _compare(Random random) {
  final sql = StringBuffer();
  final tables = [for (var t = 0; t < 3; t++) 'table $t'];
  T one<T>(List<T> list) => list[random.nextInt(list.length)];
  bool maybe(int chance) => random.nextInt(chance) == 0;

  sql.writeln('PRAGMA page_size=${512 << random.nextInt(8)};');
  sql.writeln('PRAGMA encoding="${one(['UTF-8', 'UTF-8', 'UTF-16le', 'UTF-16be'])}";');
  for (final table in tables.map(quoted)) {
    final columns = [...names]..shuffle(random);
    var used = 1 + random.nextInt(6);
    // One of them may be the rowid, and that only takes integers.
    final key = maybe(3) ? random.nextInt(used) : null;
    final isGenerated = maybe(4);
    final definitions = [
      for (var i = 0; i < used; i++)
        '${quoted(columns[i])} ${i == key ? 'INTEGER PRIMARY KEY' : one(types)}${maybe(4) ? ' DEFAULT ${one(defaults)}' : ''}',
      if (isGenerated) 'g AS (1) STORED',
    ];
    sql.writeln('CREATE TABLE $table(${definitions.join(', ')});');
    sql.writeln('BEGIN;');
    for (var stage = 0; stage < 3; stage++) {
      for (var row = random.nextInt(200); row > 0; row--) {
        final values = [
          for (var i = 0; i < used; i++) i == key ? '${random.nextInt(1 << 32) - (1 << 20)}' : one(literals),
        ];
        sql.writeln('INSERT OR IGNORE INTO $table VALUES(${values.join(', ')});');
      }
      sql.writeln('DELETE FROM $table WHERE rowid % 7 = $stage;');
      if (!isGenerated && maybe(2)) {
        sql.writeln('ALTER TABLE $table ADD COLUMN ${quoted(columns[used++])} ${one(types)} DEFAULT ${one(defaults)};');
      }
    }
    sql.writeln('COMMIT;');
  }
  final path = make('$sql');

  final database = Database.open(path);
  addTearDown(database.close);
  expect(database.tables.map((table) => table.name), tables);
  for (final table in database.tables) {
    final columns = [for (final column in table.columns) column.name];
    final expected = rowsOf(path, table.name, columns);
    var place = 0;
    for (final row in table.rows) {
      final reason = '${File(path).statSync().size} bytes, ${table.sql}, row $place';
      expect(place, lessThan(expected.length), reason: reason);
      expect([row.rowid, ...row.values], expected[place++], reason: reason);
      // Numbers that are equal may still be of two kinds.
      expect(
        row.values.map((value) => value.runtimeType),
        expected[place - 1].skip(1).map((value) => value.runtimeType),
        reason: reason,
      );
    }
    expect(place, expected.length);
  }
}
