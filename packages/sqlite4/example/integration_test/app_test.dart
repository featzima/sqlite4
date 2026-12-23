/// Runs on a phone or in an emulator: flutter test integration_test -d DEVICE
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqlite4/sqlite4.dart';
import 'package:sqlite4_example/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the app shows the mountains', (tester) async {
    await tester.pumpWidget(const ExampleApp());
    // The other isolate works in real time.
    for (var i = 0; i < 100 && find.text('K2').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Mount Everest'), findsOneWidget);
    expect(find.text('8611 m'), findsOneWidget);
    expect(find.text('First climbed in 1954'), findsNothing);
    await tester.tap(find.text('K2'));
    await tester.pumpAndSettle();
    expect(find.text('Achille Compagnoni, Lino Lacedelli'), findsOneWidget);
    expect(find.text('First climbed in 1954'), findsOneWidget);
  });

  test('every kind of value', () async {
    final database = Database.open(await copyOfAsset('values.db'));
    addTearDown(database.close);
    expect(database.userVersion, -7);
    expect(database.tables.map((table) => table.name), ['kinds', 'many', 'word']);
    final columns = database.table('kinds').columns;
    expect(columns.map((column) => column.name), ['id', 'i', 'r', 't', 'b', 'n', 'later']);
    expect(database.table('kinds').rows.map((row) => row.values.toList()), [
      [-9223372036854775808, 9223372036854775807, double.maxFinite, '', isEmpty, null, 'added'],
      [
        -1,
        -9223372036854775808,
        -double.minPositive,
        'Größe 数 😀',
        [0, 255],
        -0.1,
        'added',
      ],
      [0, 0, 0.0, 'a', List.filled(5000, 0), 281474976710656, 'added'],
      [
        4294967296,
        -1,
        2.0,
        'x' * 4000,
        [1],
        'text',
        'added',
      ],
    ]);
    expect(database.table('kinds').rows.map((row) => row['r']), everyElement(isA<double>()));
  });

  test('a table of many batches', () async {
    final database = Database.open(await copyOfAsset('values.db'));
    addTearDown(database.close);
    var number = 0;
    for (final row in database.table('many').rows) {
      number++;
      if (row.rowid != number || row['square'] != number * number) fail('$number: $row');
    }
    expect(number, 30000);
  });

  test('rows by their rowids and values', () async {
    final database = Database.open(await copyOfAsset('values.db'));
    addTearDown(database.close);
    final kinds = database.table('kinds'), many = database.table('many'), word = database.table('word');
    expect(kinds.row(-9223372036854775808)!['i'], 9223372036854775807);
    expect(kinds.row(4294967296)!['n'], 'text');
    expect(kinds.row(1), isNull);
    expect(kinds.where({'t': 'Größe 数 😀'}).single.rowid, -1);
    expect(kinds.where({'n': -0.1, 'later': 'added'}).single.rowid, -1);
    for (var number = 1; number <= 30000; number += 7) {
      if (many.row(number)?['square'] != number * number) fail('$number');
      if (many.where({'square': number * number}).single.rowid != number) fail('$number');
    }
    expect(many.where({'square': 5}), isEmpty);
    expect(word.rows.map((row) => row['word']), ['Haus', 'Größe', '数', 'дім']);
    expect(word.where({'language': 'uk', 'word': 'дім'}).single['meaning'], 'house');
    expect(word.where({'meaning': 'HOUSE'}).map((row) => row['language']), ['de', 'uk']);
  });

  test('files that cannot be read', () async {
    final folder = Directory.systemTemp.createTempSync('sqlite4');
    addTearDown(() => folder.deleteSync(recursive: true));
    Matcher throwsProblem(Problem problem) =>
        throwsA(isA<DatabaseException>().having((exception) => exception.problem, 'problem', problem));
    expect(() => Database.open('${folder.path}/none.db'), throwsProblem(.cannotOpen));
    final text = File('${folder.path}/text.db')..writeAsStringSync('no database ' * 100);
    expect(() => Database.open(text.path), throwsProblem(.notADatabase));
    final good = File(await copyOfAsset('values.db')).readAsBytesSync();
    final damaged = File('${folder.path}/damaged.db')..writeAsBytesSync(good..fillRange(200 * 1024, 201 * 1024, 255));
    final database = Database.open(damaged.path);
    addTearDown(database.close);
    expect(database.table('kinds').rows, hasLength(4));
    expect(() => database.table('many').rows.length, throwsProblem(.damaged));
  });
}
