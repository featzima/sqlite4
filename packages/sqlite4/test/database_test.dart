import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:sqlite4/sqlite4.dart';
import 'package:test/test.dart';

import 'sqlite.dart';

Database open(String path) {
  final database = Database.open(path);
  addTearDown(database.close);
  return database;
}

/// Changes some bytes of a file.
void damage(String path, int from, List<int> bytes) {
  final file = File(path).openSync(mode: .append);
  file
    ..setPositionSync(from)
    ..writeFromSync(bytes)
    ..closeSync();
}

Matcher throwsProblem(Problem problem) =>
    throwsA(isA<DatabaseException>().having((exception) => exception.problem, 'problem', problem));

void main() {
  const people = '''
    CREATE TABLE person(id INTEGER PRIMARY KEY, name TEXT NOT NULL, height REAL, photo BLOB);
    INSERT INTO person VALUES(1, 'Ada', 1.65, x'0102'), (2, 'Größe', 2, NULL), (7, '数😀', NULL, x'');
  ''';

  test('the example of the documentation', () {
    final said = <String>[];
    for (final {'name': name as String, 'height': height as double?} in open(make(people)).table('person').rows) {
      said.add('$name: ${height ?? 'unknown'}');
    }
    expect(said, ['Ada: 1.65', 'Größe: 2.0', '数😀: unknown']);
  });

  test('a row is a map', () {
    final row = open(make(people)).table('person').rows.first;
    expect(row, {
      'id': 1,
      'name': 'Ada',
      'height': 1.65,
      'photo': [1, 2],
    });
    expect(row.keys, ['id', 'name', 'height', 'photo']);
    expect(row.length, 4);
    expect(row['NAME'], 'Ada');
    expect(row.containsKey('Name'), isTrue);
    expect(row.containsKey('names'), isFalse);
    expect(row['names'], isNull);
    expect(row.at(1), 'Ada');
    expect(() => row.at(4), throwsRangeError);
    expect(() => row['name'] = 'Bob', throwsUnsupportedError);
    expect('$row', '{id: 1, name: Ada, height: 1.65, photo: [1, 2]}');
  });

  test('a blob is a copy', () {
    final row = open(make(people)).table('person').rows.first;
    (row['photo']! as Uint8List)[0] = 9;
    expect(row['photo'], [1, 2]);
  });

  test('tables and columns', () {
    final database = open(
      make('''
        CREATE TABLE "first one"(a, b VARCHAR(20) NOT NULL DEFAULT 'x', c AS (a + 1), d INT AS (a) STORED, PRIMARY KEY (a, b));
        CREATE VIEW seen AS SELECT 1;
        CREATE TABLE counted(id INTEGER PRIMARY KEY AUTOINCREMENT) STRICT;
        CREATE INDEX found ON "first one"(b);
        CREATE TABLE keyed(word TEXT PRIMARY KEY, n) WITHOUT ROWID;
      '''),
    );
    expect(database.tables.map((table) => table.name), ['first one', 'counted', 'keyed']);
    final [first, counted, keyed] = database.tables;
    expect(first.sql, startsWith('CREATE TABLE "first one"(a, b'));
    expect(first.columns.map((column) => '$column'), [
      'SqlColumn(a)',
      'SqlColumn(b VARCHAR(20))',
      'SqlColumn(c)',
      'SqlColumn(d INT)',
    ]);
    expect(first.columns.map((column) => column.isPrimaryKey), [true, true, false, false]);
    expect(first.columns.map((column) => column.isRequired), [false, true, false, false]);
    expect(first.columns.map((column) => column.isGenerated), [false, false, true, true]);
    expect([first.isStrict, first.hasRowids], [false, true]);
    expect([counted.isStrict, counted.columns.single.isRowid], [true, true]);
    expect([keyed.isStrict, keyed.hasRowids], [false, false]);
    expect('$keyed', 'SqlTable(keyed)');
    expect(() => database.tables.add(first), throwsUnsupportedError);
  });

  test('tables by name', () {
    final database = open(make('$people CREATE TABLE "Ünïcode"(a INTEGER PRIMARY KEY AUTOINCREMENT);'));
    expect(database.table('PERSON').name, 'person');
    expect(database.table('Ünïcode').rows, isEmpty);
    expect(database.table('sqlite_sequence').columns.map((column) => column.name), ['name', 'seq']);
    final schema = database.table('sqlite_master');
    expect(schema.rows.map((row) => row['name']), ['person', 'Ünïcode', 'sqlite_sequence']);
    expect(schema.columns.map((column) => column.name), ['type', 'name', 'tbl_name', 'rootpage', 'sql']);
    expect(() => database.table('nobody'), throwsArgumentError);
  });

  test('only A to Z are the same as their small letters', () {
    final database = open(
      make('''
        CREATE TABLE "Ä"("Ö" INT, "ö" INT, "Ab" INT);
        CREATE TABLE "ä"(a);
        INSERT INTO "Ä" VALUES(1, 2, 3);
      '''),
    );
    expect([database.table('Ä').name, database.table('ä').name], ['Ä', 'ä']);
    final row = database.table('Ä').rows.single;
    expect([row['Ö'], row['ö'], row['ab'], row['AB']], [1, 2, 3, 3]);
    expect(() => database.table('Ü'), throwsArgumentError);
  });

  test('what this version cannot read', () {
    final database = open(
      make('''
        CREATE VIEW seen AS SELECT 1;
        CREATE TABLE keyed(word TEXT PRIMARY KEY, n) WITHOUT ROWID;
        CREATE TABLE sums(a INT, b AS (a + 1), c INT);
        INSERT INTO sums(a, c) VALUES(1, 3);
        ALTER TABLE sums ADD COLUMN d DEFAULT (5 IS NULL);
      '''),
    );
    expect(() => database.table('seen'), throwsUnsupportedError);
    expect(() => database.table('keyed').rows, throwsUnsupportedError);
    final row = database.table('sums').rows.single;
    expect([row['a'], row['c']], [1, 3]);
    expect(() => row['b'], throwsUnsupportedError);
    expect(() => row['d'], throwsUnsupportedError);
  });

  test('the numbers of an app', () {
    final database = open(make('PRAGMA user_version=-7; PRAGMA application_id=0x7eadbeef; $people'));
    expect(database.userVersion, -7);
    expect(database.applicationId, 0x7eadbeef);
  });

  test('an empty file is an empty database', () {
    final path = '${temporary().path}/empty.db';
    File(path).createSync();
    final database = open(path);
    expect(database.tables, isEmpty);
    expect(database.userVersion, 0);
  });

  test('a path with other letters', () {
    final folder = Directory('${temporary().path}/Größe 数')..createSync();
    final path = make(people);
    File(path).copySync('${folder.path}/a b.db');
    expect(open('${folder.path}/a b.db').table('person').rows, hasLength(3));
  });

  group('files that cannot be opened:', () {
    test('there is none', () {
      final path = '${temporary().path}/none.db';
      expect(() => Database.open(path), throwsProblem(.cannotOpen));
      expect(() => Database.open(''), throwsProblem(.cannotOpen));
      try {
        Database.open(path);
      } on DatabaseException catch (exception) {
        expect('$exception', "DatabaseException: $path can't be opened");
        expect(exception.path, path);
      }
    });

    test('a folder', () => expect(() => Database.open(temporary().path), throwsA(isA<DatabaseException>())));

    test('something else', () {
      final path = '${temporary().path}/text.db';
      File(path).writeAsStringSync('This is a text and no database. ' * 100);
      expect(() => Database.open(path), throwsProblem(.notADatabase));
    });

    test('there is a log', () {
      final path = make(people);
      damage(path, 18, [2, 2]);
      File('$path-wal').writeAsBytesSync(Uint8List(100)..[0] = 1);
      expect(() => Database.open(path), throwsProblem(.hasLog));
    });

    test('there is a journal', () {
      final path = make(people);
      File('$path-journal').writeAsBytesSync(Uint8List(600)..[0] = 0xd9);
      expect(() => Database.open(path), throwsProblem(.hasJournal));
    });
  });

  test('a damaged file gives the rows before the damage', () {
    final path = make('''
      PRAGMA page_size=1024;
      CREATE TABLE t(a INTEGER PRIMARY KEY, b);
      WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 5000) INSERT INTO t SELECT i, i * i FROM n;
    ''');
    damage(path, 1024 * 40, List.filled(1024, 0xff));
    final rows = open(path).table('t').rows.iterator;
    var last = 0;
    DatabaseException? found;
    try {
      while (rows.moveNext()) {
        expect(rows.current['a'], ++last);
        expect(rows.current['b'], last * last);
      }
    } on DatabaseException catch (exception) {
      found = exception;
    }
    expect(last, allOf(greaterThan(100), lessThan(5000)));
    expect(found!.problem, Problem.damaged);
    // It doesn't go on after that.
    expect(rows.moveNext, throwsProblem(.damaged));
    expect(() => rows.current, throwsStateError);
  });

  test('a closed database', () {
    final path = make(people);
    final database = Database.open(path);
    final table = database.table('person');
    final [first, ...] = table.rows.toList();
    final iterator = table.rows.iterator;
    expect(database.isOpen, isTrue);
    database
      ..close()
      ..close();
    expect(database.isOpen, isFalse);
    // What was read stays.
    expect(first['name'], 'Ada');
    expect(database.tables, hasLength(1));
    // Nothing more can be read.
    expect(iterator.moveNext, throwsStateError);
    expect(() => table.rows.first, throwsStateError);
    expect(() => database.userVersion, throwsStateError);
  });

  test('two passes over a table at once', () {
    final database = open(
      make('''
        CREATE TABLE t(a);
        WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 20000) INSERT INTO t SELECT i FROM n;
      '''),
    );
    final rows = database.table('t').rows, one = rows.iterator, two = rows.iterator;
    for (var i = 1; i <= 20000; i++) {
      expect(one.moveNext(), isTrue);
      expect(one.current['a'], i);
      if (i.isEven) {
        expect(two.moveNext(), isTrue);
        expect(two.current['a'], i ~/ 2);
      }
    }
    expect(one.moveNext(), isFalse);
    expect(one.moveNext(), isFalse);
    expect(() => one.current, throwsStateError);
    expect(rows.length, 20000);
  });

  test('rows from another isolate', () async {
    final path = make(people);
    final rows = await Isolate.run(() {
      final database = Database.open(path);
      try {
        return database.table('person').rows.toList();
      } finally {
        database.close();
      }
    });
    expect(rows.map((row) => row['name']), ['Ada', 'Größe', '数😀']);
  });

  test('databases and rows that nobody closes', () {
    final path = make(people);
    // Without finalizers there would be no file left to open after a few hundred.
    for (var i = 0; i < 20000; i++) {
      Database.open(path).table('person').rows.iterator.moveNext();
    }
  });
}
