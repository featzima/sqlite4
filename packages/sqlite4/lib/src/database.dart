import 'dart:collection';
import 'dart:convert';
import 'dart:ffi';
import 'dart:math';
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
    for (final MapEntry(key: name, value: table) in _tables.entries)
      if (!name.startsWith('sqlite_')) table,
  ]);

  /// The table with this name. As in SQL, it doesn't matter which of the letters A to Z are capitals.
  ///
  /// It can also be one that SQLite makes for itself. `sqlite_schema` is the table that lists all others.
  SqlTable table(String name) {
    final wanted = _folded(name);
    if (wanted == 'sqlite_schema' || wanted == 'sqlite_master') return _schemaTable;
    if (_tables[wanted] case final table?) return table;
    for (final entry in _schema) {
      if (_folded(entry.name) != wanted) continue;
      if (entry.type == 'table') throw UnsupportedError('$name is a virtual table, which sqlite4 cannot read');
      if (entry.type == 'view') throw UnsupportedError('$name is a view, which sqlite4 cannot read yet');
    }
    throw ArgumentError.value(name, 'name', 'There is no such table in $path');
  }

  /// All tables that have a place in the file.
  late final Map<String, SqlTable> _tables = {
    for (final entry in _schema)
      if (entry.type == 'table' && entry.root != 0) _folded(entry.name): ._(this, entry),
  };

  late final TextEncoding _encoding = .of(_number(5));

  /// The table with the root 1 lists all tables, indexes, views and triggers.
  late final SqlTable _schemaTable = ._(this, (
    type: 'table',
    name: 'sqlite_schema',
    table: 'sqlite_schema',
    root: 1,
    sql: 'CREATE TABLE sqlite_schema(type text, name text, tbl_name text, rootpage int, sql text)',
  ));

  late final List<_Entry> _schema = [
    for (final row in _schemaTable.rows)
      if (row.values.toList() case [
        final String type,
        final String name,
        final String table,
        final int? root,
        final String? sql,
      ])
        (type: type, name: name, table: table, root: root ?? 0, sql: sql ?? '')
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

typedef _Entry = ({String type, String name, String table, int root, String sql});

/// A table of a database.
final class SqlTable._(final Database _database, final _Entry _entry) implements Finalizable {
  /// Its name.
  String get name => _entry.name;

  /// The statement that made it.
  String get sql => _entry.sql;

  /// Its columns, in the order of the statement.
  List<SqlColumn> get columns => _shape.columns;

  /// Whether each row has a number of its own, the rowid. Only a table that is made WITHOUT ROWID has none.
  bool get hasRowids => _shape.hasRowids;

  /// Whether it is STRICT, so that each column only takes values of its type.
  bool get isStrict => _shape.isStrict;

  /// All rows, in the order of their rowids. If the table has none, they are in the order of its primary key.
  ///
  /// Each time that something goes through them, they are read anew, and only as far as needed. So a large table doesn't fill
  /// the memory. If the file is damaged, this ends with a [DatabaseException], after the rows that come before.
  Iterable<SqlRow> get rows => _Rows(this);

  /// The row with this rowid, or null if there is none.
  ///
  /// It only reads the few pages that lead to the row, however large the table is.
  SqlRow? row(int rowid) {
    if (!hasRowids) throw UnsupportedError('$name is a table WITHOUT ROWID');
    final native = _database._opened;
    var status = rowsFrom(_single, native, rowid);
    if (status == Status.done) return null;
    // However little it may take, it gives a row.
    if (status == Status.row) status = rowsRead(_single, native, 0);
    if (status != Status.row) throw exceptionOf(status, _database.path);
    return ._(_shape, Values(valuesOfRows(_single)), 0);
  }

  /// The rows that have these values in these columns, in no particular order.
  ///
  /// ```dart
  /// final [ada] = database.table('person').where({'name': 'Ada', 'born': 1815}).toList();
  /// ```
  ///
  /// The values are equal if SQL's `column = value` says so. So 1 is 1.0, a column of numbers takes the text `'1'` for the
  /// number, and the column's collation decides which texts are the same. Unlike in SQL, `null` finds the rows with NULL.
  ///
  /// If the table has an index that starts with some of these columns, only a few pages have to be read. Else this goes
  /// through the whole table. Like [rows], it reads anew each time that something goes through the result.
  Iterable<SqlRow> where(Map<String, Object?> values) {
    final wanted = [
      for (final MapEntry(key: column, :value) in values.entries)
        switch (_shape.placeOf(column)) {
          final int place => (place, Value.of(value, _shape.columns[place]._affinity, _shape.encoding)),
          null => throw ArgumentError.value(column, 'values', 'The table $name has no such column'),
        },
    ];
    // In SQL, this is as good as NULL, and nothing equals that.
    if (values.values.any((value) => value is double && value.isNaN)) return const .empty();

    final Iterable<SqlRow> found;
    if (wanted.indexWhere((it) => _shape.columns[it.$1].isRowid) case final first when first >= 0) {
      final rowid = wanted.removeAt(first).$2.rowid;
      found = rowid == null ? const .empty() : _rowIn(rowid);
    } else {
      final (index, key) = _shape.indexFor(wanted);
      wanted.removeWhere(key.contains);
      found = index == null ? rows : _Rows(this, _Search(index, [for (final (_, value) in key) value]));
    }
    for (final (place, value) in wanted) {
      final column = _shape.columns[place];
      if (column._isVirtual) throw UnsupportedError(column._isMissing);
      if (value.isText && column._collation > Collation.rTrim) {
        throw UnsupportedError('$column has a collation of its own, so sqlite4 cannot compare its texts');
      }
    }
    return wanted.isEmpty ? found : found.where((row) => wanted.every((it) => row._has(it.$1, it.$2)));
  }

  Iterable<SqlRow> _rowIn(int rowid) sync* {
    if (row(rowid) case final row?) yield row;
  }

  /// What [row] reads with.
  late final Pointer<NativeRows> _single = () {
    final rows = rowsNew(_database._opened, _entry.root, _shape.width - 2);
    _RowIterator._finalizer.attach(this, rows.cast());
    return rows;
  }();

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

  String get _isMissing => '$this is generated and not STORED, so sqlite4 cannot read it yet';

  int get _collation => _marks >> 5;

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
  /// The number that the table knows this row by. If the table is WITHOUT ROWID, this throws an [UnsupportedError].
  int get rowid =>
      _shape.hasRowids ? _values.integer(_start) : throw UnsupportedError('The table of this row is WITHOUT ROWID');

  /// The value of the column at this place. It's a bit faster than asking by name.
  Object? at(int place) {
    final column = _shape.columns[place];
    if (column.isRowid) return rowid;
    final stored = _shape.stored[place];
    if (stored < 0) throw UnsupportedError(column._isMissing);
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

  /// Whether the column at this place equals a value.
  bool _has(int place, Value wanted) {
    final column = _shape.columns[place], stored = _shape.stored[place];
    final value = column.isRowid
        ? _values[_start]
        : stored < _values.integer(_start + _shape.width - 1)
        ? _values[_start + 1 + stored]
        : Value.of(column._default, Affinity.blob, _shape.encoding);
    return value.isEqual(wanted, column._collation, _shape.encoding);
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

/// An index that finds rows by the values of some columns.
final class _Index(
  final int root,

  /// The places of these columns in the table.
  final List<int> columns,

  /// How it sorts each of them, as `sqlite4_rows_found` takes it.
  final Uint8List orders,
);

/// A search for rows whose first columns in an index have these values.
final class _Search(final _Index _index, final List<Value> _values) {
  late final Uint8List key = Value.recordOf(_values);

  Pointer<NativeRows> begin(Pointer<NativeDatabase> database, int table, int columns) =>
      rowsFound(database, _index.root, table, columns, .sublistView(_index.orders, 0, _values.length));
}

/// What it takes to understand the rows of a table. The open database isn't part of it.
final class _Shape._(
  final TextEncoding encoding,
  final int _options,
  final List<SqlColumn> columns,
  final List<_Index> _indexes,
) {
  /// Finds it in the statements that made the table and its indexes.
  factory read(_Entry entry, Database database) {
    final native = columnsNew(utf8.encode(entry.sql));
    if (native == nullptr) throw DatabaseException(.damaged, database.path);
    final int options;
    final Values values;
    final Int64List indexes;
    // Where the indexes are, first those that the table's own statement makes. Those have no statement, only a name.
    final roots = <int?>[];
    try {
      options = columnsOptions(native);
      values = Values(valuesOfColumns(native));
      final others = [
        // Nothing can be known of the first table's indexes before it is read, and it has none.
        if (entry.root != 1)
          for (final other in database._schema)
            if (other.type == 'index' && _folded(other.table) == _folded(entry.name)) other,
      ];
      final named = {for (final other in others) other.name: other.root};
      for (final (:isPrimary, columns: _) in _indexesIn(numbersOfIndexes(native))) {
        final name = 'sqlite_autoindex_${entry.name}_${roots.length + 1}';
        roots.add(isPrimary && options & 1 != 0 ? entry.root : named[name]);
      }
      for (final other in others) {
        if (columnsAddIndex(native, utf8.encode(other.sql))) roots.add(other.root);
      }
      indexes = numbersOfIndexes(native);
    } finally {
      columnsFree(native.cast());
    }
    final hasRowids = options & 1 == 0;
    if (!hasRowids && !_indexesIn(indexes).any((index) => index.isPrimary)) {
      throw DatabaseException(.damaged, database.path);
    }
    // Older files have indexes with a DESC that SQLite didn't heed.
    final canDescend = roots.isNotEmpty && database._number(2) >= 4;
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
      [
        for (final (i, (:isPrimary, :columns)) in _indexesIn(indexes).indexed)
          // In a table WITHOUT ROWID, others lead to a row by its primary key. That is still to come.
          if (roots[i] case final root? when hasRowids || isPrimary)
            _Index(root, [
              for (final column in columns) column >> 3,
            ], .fromList([for (final column in columns) canDescend ? column & 7 : column & 6])),
      ],
    );
  }

  /// Takes the numbers of `sqlite4_columns_indexes` apart.
  static Iterable<({bool isPrimary, Int64List columns})> _indexesIn(Int64List numbers) sync* {
    for (var place = 0; place < numbers.length;) {
      final end = place + 1 + (numbers[place] >> 1);
      yield (isPrimary: numbers[place].isOdd, columns: .sublistView(numbers, place + 1, end));
      place = end;
    }
  }

  /// The index that starts with the most of these columns, and which ones those are, in its order.
  (_Index?, List<(int, Value)>) indexFor(List<(int, Value)> wanted) {
    (_Index?, List<(int, Value)>) best = (null, const []);
    for (final index in _indexes) {
      final key = <(int, Value)>[];
      for (final (i, place) in index.columns.indexed) {
        final next = wanted.indexWhere((it) => it.$1 == place), collation = index.orders[i] >> 1;
        // SQLite compares by the column's collation. In UTF-16, the library only knows BINARY.
        if (next < 0 || collation != columns[place]._collation) break;
        if (collation > (encoding == .utf8 ? Collation.rTrim : Collation.binary)) break;
        key.add(wanted[next]);
      }
      if (key.length > best.$2.length) best = (index, key);
    }
    return best;
  }

  bool get hasRowids => _options & 1 == 0;

  bool get isStrict => _options & 2 != 0;

  /// The columns that a record starts with. In a table WITHOUT ROWID, those are the ones of the primary key.
  late final List<int> _first = hasRowids ? const [] : _indexes.single.columns;

  /// For each column its place among those that the file has, or -1 if it isn't there.
  late final List<int> stored = () {
    var next = _first.length;
    return [
      for (final (place, column) in columns.indexed)
        column._isVirtual
            ? -1
            : _first.contains(place)
            ? _first.indexOf(place)
            : next++,
    ];
  }();

  /// How many values a row has: its rowid, those that are stored, and how many the file has of them.
  late final int width = max(_first.length, stored.reduce(max) + 1) + 2;

  late final Map<String, int> _places = {
    for (final (place, column) in columns.indexed) _folded(column.name): place,
    for (final (place, column) in columns.indexed) column.name: place,
  };

  int? placeOf(Object? name) => name is String ? _places[name] ?? _places[_folded(name)] : null;
}

/// All rows of a table, or those that an index finds for a key.
final class _Rows(final SqlTable _table, [final _Search? _search]) extends Iterable<SqlRow> {
  @override
  Iterator<SqlRow> get iterator {
    final database = _table._database, native = database._opened;
    final shape = _table._shape, root = _table._entry.root, columns = shape.width - 2;
    if (_search case final search?) {
      // In a table WITHOUT ROWID, the entries of the index are the rows.
      final rows = search.begin(native, shape.hasRowids ? root : 0, columns);
      return _RowIterator(database, shape, rows, rowsEqual(rows, native, search.key));
    }
    final rows = shape.hasRowids ? rowsNew(native, root, columns) : rowsEntries(native, root, columns);
    return _RowIterator(database, shape, rows, Status.row);
  }
}

/// Reads the rows in batches. Each batch is a copy, which stays for as long as one of its rows is in use.
final class _RowIterator implements Iterator<SqlRow>, Finalizable {
  static final NativeFinalizer _finalizer = NativeFinalizer(Native.addressOf(rowsFree));

  /// How many bytes a batch has, or more if a row is longer. The first is small, since many only want a few rows.
  static const int _least = 1 << 12, _most = 1 << 16;

  final Database _database;
  final _Shape _shape;
  Pointer<NativeRows> _native;
  int _status;
  int _enough = _least;
  Values _batch = Values((Int64List(0), Uint8List(0)));
  int _next = 0;
  SqlRow? _current;

  new(this._database, this._shape, this._native, this._status) {
    _finalizer.attach(this, _native.cast(), detach: this, externalSize: 2 * _least);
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
      _enough = min(4 * _enough, _most);
      if (_status != Status.row) _free();
    }
    _current = ._(_shape, _batch, _next);
    _next += _shape.width;
    return true;
  }

  bool _end() {
    _current = null;
    _free();
    return _status == Status.done ? false : throw exceptionOf(_status, _database.path);
  }

  void _free() {
    if (_native == nullptr) return;
    _finalizer.detach(this);
    rowsFree(_native.cast());
    _native = nullptr;
  }
}
