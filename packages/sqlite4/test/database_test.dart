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

  test('a row by its rowid', () {
    final database = open(make(people)), person = database.table('person');
    expect(person.row(7), containsPair('name', '数😀'));
    expect(person.row(7)!.rowid, 7);
    expect([person.row(3), person.row(-1), person.row(8), person.row(0x7fffffffffffffff)], everyElement(isNull));
    // Another call doesn't change it.
    final [ada, other] = [person.row(1)!, person.row(2)!];
    expect([ada['name'], other['name']], ['Ada', 'Größe']);
    expect(database.table('sqlite_schema').row(1), containsPair('name', 'person'));
  });

  group('rows by their values:', () {
    test('the example of the documentation', () {
      final database = open(
        make('''
          CREATE TABLE person(id INTEGER PRIMARY KEY, name TEXT, born INT);
          INSERT INTO person(name, born) VALUES('Ada', 1815), ('Ada', 1990), ('Grace', 1906);
        '''),
      );
      final [ada] = database.table('person').where({'name': 'Ada', 'born': 1815}).toList();
      expect(ada['id'], 1);
    });

    // The same with and without an index
    for (final index in ['', 'CREATE INDEX i ON t(a); CREATE INDEX j ON t(n, a);']) {
      final how = index.isEmpty ? 'without an index' : 'by an index';
      SqlTable table() => open(
        make('''
          CREATE TABLE t(id INTEGER PRIMARY KEY, a, n NUMERIC, s TEXT, r REAL);
          INSERT INTO t VALUES(1, 'x', 1, '1', 1), (2, 'X', 1.5, '1.5', 1.5), (3, 1, NULL, NULL, 2), (4, '1', 'x', 'x', 'x');
          INSERT INTO t VALUES(5, x'78', x'31', x'31', -0.0), (6, 1.0, 9007199254740993, '1.0', 0.0), (7, NULL, 0, '', NULL);
          $index
        '''),
      ).table('t');
      List<int> ids(SqlTable table, Map<String, Object?> values) =>
          [for (final row in table.where(values)) row.rowid]..sort();

      test('$how, by one column', () {
        final t = table();
        expect(ids(t, {'a': 'x'}), [1]);
        expect(ids(t, {'A': 'X'}), [2]);
        expect(ids(t, {'a': 1}), [3, 6]);
        expect(ids(t, {'a': 1.0}), [3, 6]);
        expect(ids(t, {'a': '1'}), [4]);
        expect(
          ids(t, {
            'a': Uint8List.fromList([0x78]),
          }),
          [5],
        );
        expect(ids(t, {'a': null}), [7]);
        expect(ids(t, {'a': 'nobody'}), isEmpty);
        expect(ids(t, {'a': double.nan}), isEmpty);
      });

      test('$how, as the column prefers it', () {
        final t = table();
        expect(
          [
            ids(t, {'n': 1}),
            ids(t, {'n': '1'}),
            ids(t, {'n': ' 1.0 '}),
            ids(t, {'n': 'x'}),
          ],
          [
            [1],
            [1],
            [1],
            [4],
          ],
        );
        expect(
          [
            ids(t, {'s': 1}),
            ids(t, {'s': 1.0}),
            ids(t, {'s': 1.5}),
            ids(t, {'s': '01'}),
          ],
          [
            [1],
            [6],
            [2],
            isEmpty,
          ],
        );
        expect(
          [
            ids(t, {'r': 0}),
            ids(t, {'r': '-0'}),
            ids(t, {'r': 1}),
            ids(t, {'r': 'x'}),
          ],
          [
            [5, 6],
            [5, 6],
            [1],
            [4],
          ],
        );
        // As a double, this integer would be the same as the one before it.
        expect(
          [
            ids(t, {'n': 9007199254740993}),
            ids(t, {'n': 9007199254740992.0}),
          ],
          [
            [6],
            isEmpty,
          ],
        );
      });

      test('$how, by several columns', () {
        final t = table();
        expect(ids(t, {'n': 1.5, 'a': 'X'}), [2]);
        expect(ids(t, {'n': 1.5, 'a': 'x'}), isEmpty);
        expect(ids(t, {'n': 1.5, 's': '1.5', 'r': 1.5}), [2]);
        expect(ids(t, {'n': null, 's': null}), [3]);
        expect(ids(t, {'a': 'x', 'A': 'x'}), [1]);
        expect(ids(t, {'a': 'x', 'A': 'X'}), isEmpty);
        expect(ids(t, {}), [1, 2, 3, 4, 5, 6, 7]);
      });

      test('$how, by the rowid', () {
        final t = table();
        expect(
          [
            ids(t, {'id': 2}),
            ids(t, {'id': 2.0}),
            ids(t, {'id': '2'}),
          ],
          [
            [2],
            [2],
            [2],
          ],
        );
        expect([
          ids(t, {'id': 2.5}),
          ids(t, {'id': 'x'}),
          ids(t, {'id': null}),
          ids(t, {'id': 9}),
        ], everyElement(isEmpty));
        expect(
          [
            ids(t, {'id': 2, 'a': 'X'}),
            ids(t, {'id': 2, 'a': 'x'}),
          ],
          [
            [2],
            isEmpty,
          ],
        );
        expect(
          [
            ids(t, {'id': 2, 'ID': 2}),
            ids(t, {'id': 2, 'ID': 3}),
          ],
          [
            [2],
            isEmpty,
          ],
        );
      });
    }

    test('a collation decides which texts are the same', () {
      for (final encoding in ['UTF-8', 'UTF-16']) {
        for (final index in ['', 'CREATE INDEX i ON t(a); CREATE INDEX j ON t(b); CREATE INDEX k ON t(c);']) {
          final t = open(
            make('''
              PRAGMA encoding='$encoding';
              CREATE TABLE t(a TEXT COLLATE NOCASE, b TEXT COLLATE RTRIM, c TEXT);
              INSERT INTO t VALUES('Ab', 'Ab', 'Ab'), ('aB', 'aB', 'aB'), ('ab ', 'ab ', 'ab '), ('Ä', 'Ä', 'Ä'), ('ä', 'ä', 'ä');
              $index
            '''),
          ).table('t');
          List<int> ids(String column, String value) => [
            for (final row in t.where({column: value})) row.rowid,
          ]..sort();
          expect(
            [ids('a', 'AB'), ids('b', 'ab'), ids('c', 'ab')],
            [
              [1, 2],
              [3],
              isEmpty,
            ],
            reason: encoding + index,
          );
          expect(
            [ids('a', 'ab '), ids('b', 'Ab   '), ids('c', 'ab ')],
            [
              [3],
              [1],
              [3],
            ],
            reason: encoding + index,
          );
          expect(
            [ids('a', 'ä'), ids('b', 'ä '), ids('c', 'ä')],
            [
              [5],
              [5],
              [5],
            ],
            reason: encoding + index,
          );
        }
      }
    });

    test('it reads only what it needs', () {
      final path = make('''
        PRAGMA page_size=1024;
        CREATE TABLE t(a INTEGER PRIMARY KEY, b UNIQUE, c);
        WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 20000) INSERT INTO t SELECT i, i * 3, i FROM n;
      ''');
      final [root, index] = [for (final row in open(path).table('sqlite_schema').rows) row['rootpage']! as int];
      final pages = File(path).lengthSync() ~/ 1024;
      // One page in ten is damaged, but neither root.
      for (var page = 10; page <= pages; page += 10) {
        if (page != root && page != index) damage(path, 1024 * (page - 1), List.filled(1024, 0xff));
      }
      final t = open(path).table('t');
      var byRowid = 0, byIndex = 0;
      for (var i = 1; i <= 20000; i += 97) {
        try {
          expect(t.row(i)!['c'], i);
          byRowid++;
          expect(t.where({'b': 3 * i}).single['a'], i);
          byIndex++;
        } on DatabaseException catch (exception) {
          expect(exception.problem, Problem.damaged);
        }
      }
      expect([byRowid, byIndex], everyElement(greaterThan(100)));
      // Nobody can go through all of it.
      expect(() => t.where({'c': 5}).length, throwsProblem(.damaged));
      expect(() => t.rows.length, throwsProblem(.damaged));
    });

    test('many rows for one value', () {
      final t = open(
        make('''
          CREATE TABLE t(a, b);
          WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 30000) INSERT INTO t SELECT i % 3, i FROM n;
          CREATE INDEX i ON t(a DESC);
        '''),
      ).table('t');
      final found = t.where({'a': 1});
      expect(found.map((row) => row['b']), [for (var i = 1; i <= 30000; i += 3) i]);
      // It reads them anew each time.
      expect([found.length, found.first['b'], found.last['b']], [10000, 1, 29998]);
    });

    test('an index of many columns', () {
      final columns = [for (var i = 0; i < 150; i++) 'c$i'];
      final t = open(
        make('''
          CREATE TABLE t(${columns.join(', ')});
          INSERT INTO t VALUES(${columns.join(', ').replaceAll('c', '')}), (${columns.map((name) => "'$name${' long' * 30}'").join(', ')});
          CREATE INDEX i ON t(${columns.join(', ')});
        '''),
      ).table('t');
      expect(t.where({for (final (i, name) in columns.indexed) name: i}).single.rowid, 1);
      expect(t.where({for (final name in columns) name: '$name${' long' * 30}'}).single.rowid, 2);
      expect(t.where({for (final name in columns) name: name}), isEmpty);
    });

    test('a value of a generated column', () {
      final database = open(
        make('''
          CREATE TABLE t(a INT, b INT AS (a * 2), c INT AS (a * 3) STORED);
          INSERT INTO t VALUES(1), (2), (3);
          CREATE INDEX i ON t(b);
          CREATE TABLE u(a INT, b INT AS (a * 2));
        '''),
      );
      expect(database.table('t').where({'b': 4}).single['a'], 2);
      expect(database.table('t').where({'c': 9}).single['a'], 3);
      expect(() => database.table('u').where({'b': 4}), throwsUnsupportedError);
    });

    test('a collation that is not one of SQLite', () {
      final path = make('''
CREATE TABLE t(a TEXT COLLATE NOCASE, b);
INSERT INTO t VALUES('x', 1), (NULL, 2);
CREATE INDEX i ON t(a);
.dbconfig defensive off
PRAGMA writable_schema=ON;
UPDATE sqlite_schema SET sql = replace(sql, 'NOCASE', 'phone');
''');
      final t = open(path).table('t');
      expect(() => t.where({'a': 'x'}), throwsUnsupportedError);
      expect(t.where({'a': null}).single['b'], 2);
      expect(t.where({'b': 1}).single['a'], 'x');
    });

    test('an index that is no help', () {
      final t = open(
        make('''
          CREATE TABLE t(a, b);
          INSERT INTO t VALUES(1, 1), (1, 2), (2, 3), (-1, 4);
          CREATE INDEX part ON t(a) WHERE b > 1;
          CREATE INDEX sizes ON t(abs(a));
        '''),
      ).table('t');
      expect(t.where({'a': 1}).map((row) => row['b']), [1, 2]);
    });

    test('what nobody can look for', () {
      final t = open(make(people)).table('person');
      expect(() => t.where({'nobody': 1}), throwsArgumentError);
      expect(() => t.where({'name': true}), throwsArgumentError);
      expect(() => t.where({'name': DateTime(2026)}), throwsArgumentError);
    });

    test('a blob that changes later', () {
      final t = open(make(people)).table('person'), photo = Uint8List.fromList([1, 2]);
      final found = t.where({'photo': photo});
      photo[0] = 9;
      expect(found.single['name'], 'Ada');
    });
  });

  group('a table WITHOUT ROWID:', () {
    const keyed = '''
      CREATE TABLE keyed(n INT, word TEXT COLLATE NOCASE, weight REAL DEFAULT 5, place INT, PRIMARY KEY(place DESC, word)) WITHOUT ROWID;
      INSERT INTO keyed VALUES(1, 'b', 1.5, 1), (2, 'A', 2, 1), (3, 'c', 2, 2);
      ALTER TABLE keyed ADD COLUMN later DEFAULT 'new';
      CREATE INDEX weights ON keyed(weight);
    ''';

    test('its rows are in the order of the key', () {
      final table = open(make(keyed)).table('keyed');
      expect(table.rows.map((row) => row['n']), [3, 2, 1]);
      expect(table.rows.last, {'n': 1, 'word': 'b', 'weight': 1.5, 'place': 1, 'later': 'new'});
      expect(table.rows.first['weight'], isA<double>());
    });

    test('its rows by their values', () {
      final table = open(make(keyed)).table('keyed');
      List<Object?> numbers(Map<String, Object?> values) =>
          [for (final row in table.where(values)) row['n']]..sort((a, b) => (a! as int) - (b! as int));
      expect(numbers({'place': 1}), [1, 2]);
      expect(numbers({'place': 1, 'word': 'a'}), [2]);
      expect(numbers({'word': 'B', 'place': 1.0}), [1]);
      expect(numbers({'word': 'C'}), [3]);
      expect(numbers({'weight': 2}), [2, 3]);
      expect(numbers({'later': 'new', 'place': 2}), [3]);
      expect(numbers({'later': 'old'}), isEmpty);
    });

    test('it has no rowids', () {
      final table = open(make(keyed)).table('keyed');
      expect(table.hasRowids, isFalse);
      expect(() => table.row(1), throwsUnsupportedError);
      expect(() => table.rows.first.rowid, throwsUnsupportedError);
      expect(() => table.where({'place': 1}).first.rowid, throwsUnsupportedError);
    });

    test('an integer as its key is no rowid', () {
      final table = open(
        make('CREATE TABLE t(a, id INTEGER PRIMARY KEY) WITHOUT ROWID; INSERT INTO t VALUES(5, 2), (6, 1);'),
      ).table('t');
      expect(table.columns.map((column) => column.isRowid), [false, false]);
      expect(table.rows.map((row) => row.values.toList()), [
        [6, 1],
        [5, 2],
      ]);
      expect(table.where({'id': 2}).single['a'], 5);
    });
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
        CREATE TABLE sums(a INT, b AS (a + 1), c INT);
        INSERT INTO sums(a, c) VALUES(1, 3);
        ALTER TABLE sums ADD COLUMN d DEFAULT (5 IS NULL);
      '''),
    );
    expect(() => database.table('seen'), throwsUnsupportedError);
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
    expect(() => table.row(1), throwsStateError);
    expect(() => table.where({'name': 'Ada'}).first, throwsStateError);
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
      final person = Database.open(path).table('person');
      person.rows.iterator.moveNext();
      person.row(1);
      person.where({'name': 'Ada'}).iterator.moveNext();
    }
  });
}
