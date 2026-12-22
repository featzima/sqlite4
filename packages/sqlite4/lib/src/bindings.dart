/// The functions of `native/sqlite4.h` that this package calls. The comments there say what they do.
///
/// For a call that takes the `.address` of a list, Dart adds a function to the library that declares the native one. It gets
/// lost if that library was compiled before the call was. So all such calls are in this file.
@DefaultAsset('package:sqlite4/src/bindings.dart')
library;

import 'dart:ffi';
import 'dart:typed_data';

final class NativeDatabase extends Opaque;

final class NativeRows extends Opaque;

final class NativeColumns extends Opaque;

/// How a call ended.
abstract final class Status {
  static const int ok = 0;
  static const int ioError = 10;
  static const int corrupt = 11;
  static const int cannotOpen = 14;
  static const int notADatabase = 26;
  static const int row = 100;
  static const int done = 101;
  static const int hasLog = 264;
  static const int hasJournal = 776;
}

/// What a value is.
abstract final class Kind {
  static const int integer = 1;
  static const int real = 2;
  static const int text = 3;
  static const int blob = 4;
  static const int nothing = 5;
}

/// What a column prefers its values to be. The numbers are SQLite's.
abstract final class Affinity {
  static const int blob = 65;
  static const int text = 66;
  static const int numeric = 67;
  static const int integer = 68;
  static const int real = 69;
}

/// What is known of a column. A number has several of these.
abstract final class Mark {
  static const int isRequired = 1;
  static const int isRowid = 2;
  static const int isVirtual = 4;
  static const int isStored = 8;
  static const int isKey = 16;
}

/// How a column's default is written.
abstract final class Default {
  static const int none = 0;
  static const int number = 1;
  static const int text = 2;
  static const int blob = 3;
  static const int other = 4;
}

/// Opens the database whose path has these bytes. If that fails, it gives no database, and the number says why.
(Pointer<NativeDatabase>, int) openDatabase(Uint8List path) {
  final status = Uint32List(1);
  final database = _databaseOpen(path.address, path.length, status.address);
  return (database, status[0]);
}

/// Reads a CREATE TABLE statement, or gives nothing if it is none.
Pointer<NativeColumns> columnsNew(Uint8List sql) => _columnsNew(sql.address, sql.length);

/// A copy of the rows that were read last.
(Int64List, Uint8List) valuesOfRows(Pointer<NativeRows> rows) {
  // C writes a `size_t`, which has only half of these bytes on some processors: the lower half, and the other one stays 0.
  final count = Uint64List(1), size = Uint64List(1);
  final numbers = _rowsNumbers(rows, count.address.cast()), bytes = _rowsBytes(rows, size.address.cast());
  return (.fromList(numbers.asTypedList(count[0])), .fromList(bytes.asTypedList(size[0])));
}

/// A copy of what is known of the columns.
(Int64List, Uint8List) valuesOfColumns(Pointer<NativeColumns> columns) {
  final count = Uint64List(1), size = Uint64List(1);
  final numbers = _columnsNumbers(columns, count.address.cast()), bytes = _columnsBytes(columns, size.address.cast());
  return (.fromList(numbers.asTypedList(count[0])), .fromList(bytes.asTypedList(size[0])));
}

@Native<Pointer<NativeDatabase> Function(Pointer<Uint8>, Size, Pointer<Uint32>)>(
  symbol: 'sqlite4_database_open',
  isLeaf: true,
)
external Pointer<NativeDatabase> _databaseOpen(Pointer<Uint8> path, int size, Pointer<Uint32> status);

@Native<Void Function(Pointer<Void>)>(symbol: 'sqlite4_database_free', isLeaf: true)
external void databaseFree(Pointer<Void> database);

@Native<Int64 Function(Pointer<NativeDatabase>, Uint32)>(symbol: 'sqlite4_database_number', isLeaf: true)
external int databaseNumber(Pointer<NativeDatabase> database, int which);

@Native<Pointer<NativeRows> Function(Pointer<NativeDatabase>, Uint32, Size)>(symbol: 'sqlite4_rows_new', isLeaf: true)
external Pointer<NativeRows> rowsNew(Pointer<NativeDatabase> database, int root, int columns);

@Native<Void Function(Pointer<Void>)>(symbol: 'sqlite4_rows_free', isLeaf: true)
external void rowsFree(Pointer<Void> rows);

/// This one may read many pages, so it isn't a leaf: other isolates can go on meanwhile.
@Native<Uint32 Function(Pointer<NativeRows>, Pointer<NativeDatabase>, Size)>(symbol: 'sqlite4_rows_read')
external int rowsRead(Pointer<NativeRows> rows, Pointer<NativeDatabase> database, int enough);

@Native<Pointer<Int64> Function(Pointer<NativeRows>, Pointer<Size>)>(symbol: 'sqlite4_rows_numbers', isLeaf: true)
external Pointer<Int64> _rowsNumbers(Pointer<NativeRows> rows, Pointer<Size> count);

@Native<Pointer<Uint8> Function(Pointer<NativeRows>, Pointer<Size>)>(symbol: 'sqlite4_rows_bytes', isLeaf: true)
external Pointer<Uint8> _rowsBytes(Pointer<NativeRows> rows, Pointer<Size> size);

@Native<Pointer<NativeColumns> Function(Pointer<Uint8>, Size)>(symbol: 'sqlite4_columns_new', isLeaf: true)
external Pointer<NativeColumns> _columnsNew(Pointer<Uint8> sql, int size);

@Native<Void Function(Pointer<Void>)>(symbol: 'sqlite4_columns_free', isLeaf: true)
external void columnsFree(Pointer<Void> columns);

@Native<Uint32 Function(Pointer<NativeColumns>)>(symbol: 'sqlite4_columns_options', isLeaf: true)
external int columnsOptions(Pointer<NativeColumns> columns);

@Native<Pointer<Int64> Function(Pointer<NativeColumns>, Pointer<Size>)>(symbol: 'sqlite4_columns_numbers', isLeaf: true)
external Pointer<Int64> _columnsNumbers(Pointer<NativeColumns> columns, Pointer<Size> count);

@Native<Pointer<Uint8> Function(Pointer<NativeColumns>, Pointer<Size>)>(symbol: 'sqlite4_columns_bytes', isLeaf: true)
external Pointer<Uint8> _columnsBytes(Pointer<NativeColumns> columns, Pointer<Size> size);
