/// The SQLite library, rewritten in Rattle. So far it reads the tables of databases, with code that is formally proven to be
/// right.
///
/// ```dart
/// final database = Database.open('contacts.db');
/// for (final {'name': name as String, 'age': age as int?} in database.table('person').rows) {
///   print('$name is ${age ?? 'of unknown age'}');
/// }
/// final [ada] = database.table('person').where({'name': 'Ada', 'age': 36}).toList();
/// database.close();
/// ```
library;

export 'src/database.dart' show Database, SqlColumn, SqlRow, SqlTable;
export 'src/exception.dart' show DatabaseException, Problem;
