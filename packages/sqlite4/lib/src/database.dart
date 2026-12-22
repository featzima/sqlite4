import 'dart:collection';
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'bindings.dart';
import 'defaults.dart';
import 'exception.dart';
import 'values.dart';

/// A database file that is open for reading.
///
/// While it is open, nothing may write to the file, neither this app nor another one. The other isolates of an app can't use
/// this object, but each of them can open the same file.
final class Database._(
  /// The path that it was opened with.
  final String path,
  var Pointer<NativeDatabase> _native,
) implements Finalizable {
  static final NativeFinalizer _finalizer = NativeFinalizer(Native.addressOf(databaseFree));

  this {
    _finalizer.attach(this, _native.cast(), detach: this);
  }

  /// Opens a file. It throws a [DatabaseException] if there is none, or if it can't be read.
  factory open(String path) {
    final (native, status) = openDatabase(utf8.encode(path));
    if (native == nullptr) throw exceptionOf(status, path);
    return ._(path, native);
  }

  /// Whether nobody has closed it yet.
  bool get isOpen => _native != nullptr;

  /// Closes the file. The rows that were read before stay as they are. Closing it twice does no harm.
  void close() {
    if (!isOpen) return;
    _finalizer.detach(this);
    databaseFree(_native.cast());
    _native = nullptr;
  }

  /// The number that an app can keep in its database, such as the version of its tables. In SQL it's `PRAGMA user_version`.
  int get userVersion => _number(6).toSigned(32);

  /// The number that says which app the database belongs to. In SQL it's `PRAGMA application_id`.
  int get applicationId => _number(8).toSigned(32);

  /// The tables in the order in which they were made, without virtual ones and those that SQLite makes for itself.
  late final List<SqlTable> tables = .unmodifiable([
    for (final entry in _schema)
      if (entry.type == 'table' && entry.root != 0 && !_folded(entry.name).startsWith('sqlite_'))
        SqlTable._(this, entry),
  ]);

  /// The table with this name. As in SQL, it doesn't matter which of the letters A to Z are capitals.
  ///
  /// It can also be one that SQLite makes for itself. `sqlite_schema` is the table that lists all others.
  SqlTable table(String name) {
    final wanted = _folded(name);
    if (wanted == 'sqlite_schema' || wanted == 'sqlite_master') return ._(this, _schemaEntry);
    for (final entry in _schema) {
      if (_folded(entry.name) != wanted) continue;
      if (entry.type == 'table' && entry.root != 0) return ._(this, entry);
      if (entry.type == 'table') throw UnsupportedError('$name is a virtual table, which sqlite4 cannot read');
      if (entry.type == 'view') throw UnsupportedError('$name is a view, which sqlite4 cannot read yet');
    }
    throw ArgumentError.value(name, 'name', 'There is no such table in $path');
  }

  late final TextEncoding _encoding = .of(_number(5));

  /// What the table with the root 1 says of all tables, indexes, views and triggers.
  late final List<_Entry> _schema = [
    for (final row in SqlTable._(this, _schemaEntry).rows)
      if (row.values.toList() case [final String type, final String name, _, final int? root, final String? sql])
        (type: type, name: name, root: root ?? 0, sql: sql ?? '')
      else
        throw DatabaseException(.damaged, path),
  ];

  int _number(int which) {
    final number = databaseNumber(_opened, which);
    if (number < 0) throw DatabaseException(.ioError, path);
    return number;
  }

  Pointer<NativeDatabase> get _opened => isOpen ? _native : throw StateError('The database $path is closed');
}

/// A name as SQLite compares it. Only the letters A to Z are the same as their small ones.
String _folded(String name) => name.replaceAllMapped(RegExp('[A-Z]+'), (letters) => letters[0]!.toLowerCase());

typedef _Entry = ({String type, String name, int root, String sql});

const _Entry _schemaEntry = (
  type: 'table',
  name: 'sqlite_schema',
  root: 1,
  sql: 'CREATE TABLE sqlite_schema(type text, name text, tbl_name text, rootpage int, sql text)',
);

/// A table of a database.
final class SqlTable._(final Database _database, final _Entry _entry) {
  /// Its name.
  String get name => _entry.name;

  /// The statement that made it.
  String get sql => _entry.sql;

  /// Its columns, in the order of the statement.
  List<SqlColumn> get columns => _shape.columns;

  /// Whether each row has a number of its own, the rowid. This version can't read tables that are made WITHOUT ROWID.
  bool get hasRowids => _shape.hasRowids;

  /// Whether it is STRICT, so that each column only takes values of its type.
  bool get isStrict => _shape.isStrict;

  /// All rows, in the order of their rowids.
  ///
  /// Each time that something goes through them, they are read anew, and only as far as needed. So a large table doesn't fill
  /// the memory. If the file is damaged, this ends with a [DatabaseException], after the rows that come before.
  Iterable<SqlRow> get rows =>
      hasRowids ? _Rows(this) : throw UnsupportedError('$name is a table WITHOUT ROWID, which sqlite4 cannot read yet');

  late final _Shape _shape = .read(_entry, _database);

  @override
  String toString() => 'SqlTable($name)';
}

/// A column of a table.
final class SqlColumn._(
  /// Its name.
  final String name,

  /// Its type as the statement has it, such as `VARCHAR(20)`, or nothing if it has none.
  final String type,
  final int _affinity,
  final int _marks,
  final int _defaultKind,
  final String _defaultText,
) {
  /// Whether it is NOT NULL.
  bool get isRequired => _marks & Mark.isRequired != 0;

  /// Whether it belongs to the primary key.
  bool get isPrimaryKey => _marks & Mark.isKey != 0;

  /// Whether it is an `INTEGER PRIMARY KEY`, and so another name for the rowid.
  bool get isRowid => _marks & Mark.isRowid != 0;

  /// Whether an expression gives its value. If it isn't STORED, the file doesn't have the value, and this version can't work
  /// it out.
  bool get isGenerated => _marks & (Mark.isVirtual | Mark.isStored) != 0;

  bool get _isVirtual => _marks & Mark.isVirtual != 0;

  /// What it holds in the rows that are older than the column.
  late final Object? _default = _defaultKind == Default.other
      ? throw UnsupportedError('A row has no value for $name, and sqlite4 cannot work out its default yet')
      : defaultValue(_defaultKind, _defaultText, _affinity);

  @override
  String toString() => type.isEmpty ? 'SqlColumn($name)' : 'SqlColumn($name $type)';
}

/// A row of a table, as a map from the names of its columns to their values.
///
/// Like any map it can be taken apart by a pattern. An `int`, `double`, `String`, `Uint8List` or `null` stands for each value.
/// As in SQL, it doesn't matter which of the letters A to Z in a name are capitals. A row doesn't need the database any more,
/// so it can be sent to another isolate.
final class SqlRow._(final _Shape _shape, final Values _values, final int _start)
    extends UnmodifiableMapBase<String, Object?> {
  /// The number that the table knows this row by.
  int get rowid => _values.integer(_start);

  /// The value of the column at this place. It's a bit faster than asking by name.
  Object? at(int place) {
    final column = _shape.columns[place];
    if (column.isRowid) return rowid;
    final stored = _shape.stored[place];
    if (stored < 0) throw UnsupportedError('$column is generated and not STORED, so sqlite4 cannot read it yet');
    if (stored >= _values.integer(_start + _shape.width - 1)) return column._default;
    final value = _start + 1 + stored;
    return switch (_values.kind(value)) {
      Kind.integer when column._affinity == Affinity.real => _values.integer(value).toDouble(),
      Kind.integer => _values.integer(value),
      Kind.real => _values.real(value),
      Kind.text => _shape.encoding.decode(_values.bytes(value)),
      Kind.blob => Uint8List.fromList(_values.bytes(value)),
      _ => null,
    };
  }

  @override
  Object? operator [](Object? key) => switch (_shape.placeOf(key)) {
    final int place => at(place),
    null => null,
  };

  @override
  bool containsKey(Object? key) => _shape.placeOf(key) != null;

  @override
  int get length => _shape.columns.length;

  @override
  Iterable<String> get keys => _shape.columns.map((column) => column.name);

  @override
  Iterable<Object?> get values => .generate(length, at);
}

/// What it takes to understand the rows of a table. The open database isn't part of it.
final class _Shape._(final TextEncoding encoding, final int _options, final List<SqlColumn> columns) {
  /// Finds it in the statement that made the table.
  factory read(_Entry entry, Database database) {
    final native = columnsNew(utf8.encode(entry.sql));
    if (native == nullptr) throw DatabaseException(.damaged, database.path);
    final int options;
    final Values values;
    try {
      options = columnsOptions(native);
      values = Values(valuesOfColumns(native));
    } finally {
      columnsFree(native.cast());
    }
    String text(int place) => TextEncoding.utf8.decode(values.bytes(place));
    return ._(
      database._encoding,
      options,
      .unmodifiable([
        for (var i = 0; i < values.length; i += 6)
          SqlColumn._(
            text(i),
            text(i + 1),
            values.integer(i + 2),
            values.integer(i + 3),
            values.integer(i + 4),
            text(i + 5),
          ),
      ]),
    );
  }

  bool get hasRowids => _options & 1 == 0;

  bool get isStrict => _options & 2 != 0;

  /// For each column its place among those that the file has, or -1 if it isn't there.
  late final List<int> stored = () {
    var next = 0;
    return [for (final column in columns) column._isVirtual ? -1 : next++];
  }();

  /// How many values a row has: its rowid, those that are stored, and how many the file has of them.
  late final int width = columns.where((column) => !column._isVirtual).length + 2;

  late final Map<String, int> _places = {
    for (final (place, column) in columns.indexed) _folded(column.name): place,
    for (final (place, column) in columns.indexed) column.name: place,
  };

  int? placeOf(Object? name) => name is String ? _places[name] ?? _places[_folded(name)] : null;
}

final class _Rows(final SqlTable _table) extends Iterable<SqlRow> {
  @override
  Iterator<SqlRow> get iterator => _RowIterator(_table._database, _table._shape, _table._entry.root);
}

/// Reads the rows in batches. Each batch is a copy, which stays for as long as one of its rows is in use.
final class _RowIterator implements Iterator<SqlRow>, Finalizable {
  static final NativeFinalizer _finalizer = NativeFinalizer(Native.addressOf(rowsFree));

  /// How many bytes a batch has, or more if a row is longer.
  static const int _enough = 1 << 16;

  final Database _database;
  final _Shape _shape;
  Pointer<NativeRows> _native;
  Values _batch = Values((Int64List(0), Uint8List(0)));
  int _next = 0;
  int _status = Status.row;
  SqlRow? _current;

  new(this._database, this._shape, int root) : _native = rowsNew(_database._opened, root, _shape.width - 2) {
    _finalizer.attach(this, _native.cast(), detach: this, externalSize: 2 * _enough);
  }

  @override
  SqlRow get current => _current ?? (throw StateError('There is no row here'));

  @override
  bool moveNext() {
    while (_next == _batch.length) {
      if (_status != Status.row) return _end();
      _status = rowsRead(_native, _database._opened, _enough);
      _batch = Values(valuesOfRows(_native));
      _next = 0;
    }
    _current = ._(_shape, _batch, _next);
    _next += _shape.width;
    return true;
  }

  bool _end() {
    _current = null;
    if (_native != nullptr) {
      _finalizer.detach(this);
      rowsFree(_native.cast());
      _native = nullptr;
    }
    return _status == Status.done ? false : throw exceptionOf(_status, _database.path);
  }
}
