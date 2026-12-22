import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';

/// SQLite's own shell, which makes the databases and knows the right answers.
final String shell = Platform.environment['SQLITE3'] ?? 'sqlite3';

/// A folder that is gone after the test.
Directory temporary() {
  final folder = Directory.systemTemp.createTempSync('sqlite4');
  addTearDown(() => folder.deleteSync(recursive: true));
  return folder;
}

/// Runs statements in a database file, and gives what the shell prints.
String run(String path, String sql) {
  // The statements may be too long for an argument, so they are in a file.
  final script = File('$path.sql')..writeAsStringSync(sql);
  final result = Process.runSync(
    shell,
    ['-batch', path, '.read "${script.path}"'],
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
  script.deleteSync();
  if (result.exitCode != 0) throw StateError('SQLite says: ${result.stderr}');
  return result.stdout as String;
}

/// Makes a database, and gives its path.
String make(String sql) {
  final path = '${temporary().path}/test.db';
  run(path, sql);
  return path;
}

String quoted(String name) => '"${name.replaceAll('"', '""')}"';

/// All rows of a table as SQLite reads them, with the rowid in front of each.
List<List<Object?>> rowsOf(String path, String table, List<String> columns) {
  final values = [
    for (final column in columns.map(quoted))
      "substr(typeof($column), 1, 1) || CASE typeof($column) WHEN 'text' THEN hex($column) WHEN 'blob' THEN hex($column) "
          "WHEN 'real' THEN quote($column) WHEN 'null' THEN '' ELSE $column END",
  ];
  final encoding = run(path, 'PRAGMA encoding;').trim();
  final said = run(path, '.mode list\nSELECT ${['rowid', ...values].join(', ')} FROM ${quoted(table)} ORDER BY rowid;');
  return [
    for (final line in const LineSplitter().convert(said))
      switch (line.split('|')) {
        [final rowid, ...final rest] => [int.parse(rowid), for (final value in rest) _value(value, encoding)],
        _ => throw StateError(line),
      },
  ];
}

Object? _value(String said, String encoding) {
  final text = said.substring(1);
  Uint8List bytes() =>
      .fromList([for (var i = 0; i < text.length; i += 2) int.parse(text.substring(i, i + 2), radix: 16)]);
  return switch (said[0]) {
    'i' => int.parse(text),
    'r' => double.parse(text),
    't' when encoding == 'UTF-8' => utf8.decode(bytes(), allowMalformed: true),
    't' => _utf16(ByteData.sublistView(bytes()), encoding == 'UTF-16le' ? Endian.little : Endian.big),
    'b' => bytes(),
    _ => null,
  };
}

String _utf16(ByteData data, Endian order) =>
    String.fromCharCodes([for (var i = 0; i < data.lengthInBytes; i += 2) data.getUint16(i, order)]);
