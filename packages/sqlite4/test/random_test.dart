/// Compares what the package reads with what SQLite reads, on random databases.
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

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

/// Texts that some collations take for the same.
const words = [
  "'a'",
  "'A'",
  "'a  '",
  "'A '",
  "'äb'",
  "'ÄB'",
  "'äB '",
  "char(65, 0, 98)",
  "char(97, 0, 99)",
  "''",
  "'  '",
];
const collations = ['', '', '', ' COLLATE NOCASE', ' COLLATE RTRIM', ' COLLATE BINARY'];
const orders = ['', '', ' ASC', ' DESC'];

void main() {
  // More of them: SEEDS=1000 dart test test/random_test.dart
  final count = int.parse(Platform.environment['SEEDS'] ?? '60');
  for (var seed = 0; seed < count; seed++) {
    test('database $seed', () => _compare(Random(seed)));
  }
}

T _one<T>(Random random, List<T> list) => list[random.nextInt(list.length)];

void _compare(Random random) {
  final sql = StringBuffer();
  final tables = [for (var t = 0; t < 4; t++) 'table $t'];
  T one<T>(List<T> list) => _one(random, list);
  bool maybe(int chance) => random.nextInt(chance) == 0;

  final encoding = one(['UTF-8', 'UTF-8', 'UTF-16le', 'UTF-16be']);
  sql.writeln('PRAGMA page_size=${512 << random.nextInt(8)};');
  sql.writeln('PRAGMA encoding="$encoding";');
  // In such a file, SQLite doesn't heed a DESC in an index.
  if (maybe(4)) sql.writeln('.dbconfig legacy_file_format on');
  for (final table in tables.map(quoted)) {
    final columns = [...names]..shuffle(random);
    var used = 1 + random.nextInt(6);
    // One of them may be the rowid, and that only takes integers.
    final key = maybe(3) ? random.nextInt(used) : null;
    final isGenerated = maybe(4), hasRowids = !maybe(3);
    String part() => '${quoted(columns[random.nextInt(used)])}${one(collations)}${one(orders)}';
    String parts() => {for (var i = random.nextInt(3); i >= 0; i--) part()}.join(', ');
    final definitions = [
      for (var i = 0; i < used; i++)
        '${quoted(columns[i])} ${i == key ? 'INTEGER${maybe(2) || !hasRowids ? '' : ' PRIMARY KEY'}' : one(types)}'
            '${one(collations)}${maybe(4) ? ' DEFAULT ${one(defaults)}' : ''}${maybe(12) ? ' UNIQUE' : ''}',
      // Each row has a number that tells it from the others.
      'nr INT',
      if (isGenerated) 'g AS (1) STORED',
      if (!hasRowids) 'PRIMARY KEY (${parts()})',
      if (maybe(6)) 'UNIQUE (${parts()})',
    ];
    sql.writeln('CREATE TABLE $table(${definitions.join(', ')})${hasRowids ? '' : ' WITHOUT ROWID'};');
    void index() {
      final name = quoted('index ${sql.length}');
      sql.writeln(
        maybe(8)
            ? 'CREATE INDEX $name ON $table(${part()}) WHERE ${quoted(columns[0])} IS NOT NULL;'
            : maybe(8)
            ? 'CREATE INDEX $name ON $table(hex(${quoted(columns[0])}), ${part()});'
            : 'CREATE INDEX $name ON $table(${parts()});',
      );
    }

    if (maybe(2)) index();
    sql.writeln('BEGIN;');
    var number = 0;
    final into = <String>['nr'];
    for (var stage = 0; stage < 3; stage++) {
      into.addAll([for (var i = into.length - 1; i < used; i++) quoted(columns[i])]);
      for (var row = random.nextInt(200); row > 0; row--) {
        final values = [
          for (var i = 0; i < used; i++)
            i == key ? '${random.nextInt(1 << 32) - (1 << 20)}' : one(maybe(3) ? words : literals),
        ];
        sql.writeln('INSERT OR IGNORE INTO $table(${into.join(', ')}) VALUES(${number++}, ${values.join(', ')});');
      }
      sql.writeln('DELETE FROM $table WHERE nr % 7 = $stage;');
      if (!isGenerated && maybe(2)) {
        sql.writeln(
          'ALTER TABLE $table ADD COLUMN ${quoted(columns[used++])} ${one(types)}${one(collations)} DEFAULT ${one(defaults)};',
        );
      }
      if (maybe(2)) index();
    }
    sql.writeln('COMMIT;');
  }
  final path = make('$sql');

  final database = Database.open(path);
  addTearDown(database.close);
  expect(database.tables.map((table) => table.name), tables);
  for (final table in database.tables) {
    final columns = [for (final column in table.columns) column.name];
    final expected = rowsOf(path, table.name, columns, hasRowids: table.hasRowids);
    var place = 0;
    for (final row in table.rows) {
      final reason = '${File(path).statSync().size} bytes, ${table.sql}, row $place';
      expect(place, lessThan(expected.length), reason: reason);
      expect([if (table.hasRowids) row.rowid, ...row.values], expected[place++], reason: reason);
      // Numbers that are equal may still be of two kinds.
      expect(
        row.values.map((value) => value.runtimeType),
        expected[place - 1].skip(table.hasRowids ? 1 : 0).map((value) => value.runtimeType),
        reason: reason,
      );
    }
    expect(place, expected.length);
    _lookUp(random, path, table);
    if (table.hasRowids) _lookUpRowids(random, table);
  }
}

/// Finds rows by a few of their values, and compares with what SQLite finds.
void _lookUp(Random random, String path, SqlTable table) {
  final rows = table.rows.toList(), columns = table.columns;
  final wanted = [
    for (var i = 0; i < 40; i++)
      () {
        final row = rows.isEmpty ? null : _one(random, rows);
        return {
          for (var many = random.nextInt(3); many >= 0; many--)
            if (_one(random, columns).name case final name) name: _like(random, row?[name]),
        };
      }(),
  ];
  final said = run(
    path,
    [
      for (final (i, values) in wanted.indexed)
        'SELECT $i, nr FROM ${quoted(table.name)} WHERE '
            '${[for (final MapEntry(:key, :value) in values.entries) '${quoted(key)} IS ${literal(value)}'].join(' AND ')};',
    ].join('\n'),
  );
  final expected = [for (final _ in wanted) <int>{}];
  for (final line in said.split('\n').where((line) => line.isNotEmpty)) {
    final [i, number] = line.split('|');
    expected[int.parse(i)].add(int.parse(number));
  }
  for (final (i, values) in wanted.indexed) {
    final found = table.where(values), numbers = [for (final row in found) row['nr']! as int];
    final reason = '${table.sql}, ${{for (final MapEntry(:key, :value) in values.entries) key: literal(value)}}';
    expect(numbers.toSet(), expected[i], reason: reason);
    expect(numbers.length, expected[i].length, reason: reason);
    // It has whole rows.
    for (final row in found.take(3)) {
      expect('$row', '${rows.singleWhere((it) => it['nr'] == row['nr'])}');
    }
  }
}

void _lookUpRowids(Random random, SqlTable table) {
  final rows = {for (final row in table.rows) row.rowid: '$row'};
  for (final rowid in [
    for (final rowid in rows.keys.take(200)) ...[rowid, rowid + 1, rowid - 1],
    for (var i = 0; i < 20; i++) random.nextInt(1 << 32),
    ...[0, 1, -1, -0x8000000000000000, 0x7fffffffffffffff],
  ]) {
    final row = table.row(rowid);
    expect(row == null ? null : '$row', rows[rowid]);
    if (row != null) expect(row.rowid, rowid);
  }
}

/// The same value, or one that some column takes for the same, or another one.
Object? _like(Random random, Object? value) => switch (value) {
  final int number => _one(random, [number, number, number, number.toDouble(), '$number', ' $number ', number + 1]),
  final double number => _one(random, [
    ...[number, number, number, '$number', number / 2],
    if (number.isFinite) number.truncate(),
  ]),
  final String text => _one(random, [
    ...[text, text, text, text.toUpperCase(), text.toLowerCase(), '$text ', text.trimRight()],
    ...[?num.tryParse(text)],
  ]),
  final Uint8List bytes => _one(random, [bytes, bytes, 'a', Uint8List(1)]),
  _ => _one(random, [null, null, 0, '', 'a', 1.5]),
};

/// How SQL writes a value.
String literal(Object? value) => switch (value) {
  null => 'NULL',
  double(isInfinite: true) => value < 0 ? '-9e999' : '9e999',
  final String text when text.contains('\x00') => 'char(${text.runes.join(', ')})',
  final String text => "'${text.replaceAll("'", "''")}'",
  final Uint8List bytes => "x'${bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join()}'",
  _ => '$value',
};
