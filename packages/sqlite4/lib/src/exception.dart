import 'bindings.dart';

/// Why a database can't be read.
enum Problem(final String _words) {
  /// There is no such file, or the app may not read it.
  cannotOpen("can't be opened"),

  /// The system fails to read the file.
  ioError("can't be read"),

  /// The file is something else.
  notADatabase('is not a database'),

  /// Parts of the file make no sense.
  damaged('is damaged'),

  /// A write-ahead log lies beside the file, with the same name and `-wal` at its end. It may have newer changes, which this
  /// version can't read.
  hasLog("has a write-ahead log, which this version of sqlite4 can't read"),

  /// A journal lies beside the file, with the same name and `-journal` at its end. So a program stopped in the middle of a
  /// change, and SQLite has to take that back first.
  hasJournal("has the journal of an unfinished change, which this version of sqlite4 can't take back");

  static Problem _of(int status) => switch (status) {
    Status.cannotOpen => .cannotOpen,
    Status.ioError => .ioError,
    Status.notADatabase => .notADatabase,
    Status.corrupt => .damaged,
    Status.hasLog => .hasLog,
    Status.hasJournal => .hasJournal,
    _ => throw StateError('sqlite4 knows no status $status'),
  };
}

/// A database can't be opened, or can't be read any further.
final class DatabaseException(
  /// What is wrong.
  final Problem problem,

  /// The path of the database.
  final String path,
) implements Exception {
  @override
  String toString() => 'DatabaseException: $path ${problem._words}';
}

/// Only for this package, since nobody else has these numbers.
DatabaseException exceptionOf(int status, String path) => DatabaseException(Problem._of(status), path);
