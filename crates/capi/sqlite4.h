/* sqlite4.h: what this library offers to C, Dart, Swift and Kotlin so far. It reads the tables of SQLite's databases, finds
** rows by their rowids and by indexes, and reads and writes SQLite's rows as bytes.
**
** Behind each function stands one of crates/capi/src/lib.rt with the same name, which is proven to be right for all
** arguments. No proof sees the callers, so these are their duties:
**
**   - A pointer with a size points to that many bytes, and nobody changes them during the call. It may be NULL if the
**     size is 0. Memory that a function writes to overlaps nothing else that it was given.
**   - A row doesn't copy texts and blobs. The record that sqlite4_row_read was given, and the bytes that were given to
**     sqlite4_row_add_text and sqlite4_row_add_blob, stay as they are until the row is cleared, read again or freed.
**   - Only one thread at a time uses a row, a database or a table's rows. Any thread may be the next, and different ones
**     are independent.
**   - Nobody writes to a database file while it is open.
**   - No call comes from a signal handler, and none is cut short by longjmp.
**
** The library ends the program if it runs out of memory, or if a pointer is NULL that must not be.
*/
#ifndef SQLITE4_H
#define SQLITE4_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define SQLITE4_API __attribute__((visibility("default")))
#ifdef __clang__
#pragma clang assume_nonnull begin
#define SQLITE4_NULLABLE _Nullable
#else
#define SQLITE4_NULLABLE
#endif
#ifdef __cplusplus
extern "C" {
#endif

/* ---- Variable-length integers, which take one to nine bytes */

/* Reads the integer at the start of the bytes. Returns its length, or 0 if the bytes end too early. */
SQLITE4_API size_t sqlite4_varint_read(const uint8_t *SQLITE4_NULLABLE bytes, size_t size, uint64_t *value);

/* Writes an integer to the start of the bytes. Returns its length, or 0 if there is no room. */
SQLITE4_API size_t sqlite4_varint_write(uint8_t *SQLITE4_NULLABLE bytes, size_t size, uint64_t value);

/* ---- Rows */

typedef struct sqlite4_row sqlite4_row;

/* What a column holds. The numbers are those of SQLITE_INTEGER, SQLITE_FLOAT, SQLITE_TEXT, SQLITE_BLOB, SQLITE_NULL. */
enum { SQLITE4_INTEGER = 1, SQLITE4_REAL = 2, SQLITE4_TEXT = 3, SQLITE4_BLOB = 4, SQLITE4_NULL = 5 };

/* A row without columns. The caller frees it with sqlite4_row_free, which also takes NULL. */
SQLITE4_API sqlite4_row *sqlite4_row_new(void);
SQLITE4_API void sqlite4_row_free(sqlite4_row *SQLITE4_NULLABLE row);

/* Reads the first `wanted` columns of a record, or all if there are fewer, in place of the row's own. If they are
** damaged, it returns false and the row has no columns. */
SQLITE4_API bool sqlite4_row_read(sqlite4_row *row, const uint8_t *SQLITE4_NULLABLE record, size_t size, size_t wanted);

SQLITE4_API size_t sqlite4_row_columns(const sqlite4_row *row);

/* A column's value. One that the row doesn't have is NULL. An integer or a real of another kind is 0, and bytes of
** another kind have the size 0. */
SQLITE4_API uint32_t sqlite4_row_kind(const sqlite4_row *row, size_t column);
SQLITE4_API int64_t sqlite4_row_integer(const sqlite4_row *row, size_t column);
SQLITE4_API double sqlite4_row_real(const sqlite4_row *row, size_t column);
SQLITE4_API const uint8_t *sqlite4_row_bytes(const sqlite4_row *row, size_t column, size_t *size);

/* These add a column at the end. A real that isn't a number is written as NULL, as in SQLite. */
SQLITE4_API void sqlite4_row_clear(sqlite4_row *row);
SQLITE4_API void sqlite4_row_add_null(sqlite4_row *row);
SQLITE4_API void sqlite4_row_add_integer(sqlite4_row *row, int64_t value);
SQLITE4_API void sqlite4_row_add_real(sqlite4_row *row, double value);
SQLITE4_API void sqlite4_row_add_text(sqlite4_row *row, const uint8_t *SQLITE4_NULLABLE text, size_t size);
SQLITE4_API void sqlite4_row_add_blob(sqlite4_row *row, const uint8_t *SQLITE4_NULLABLE blob, size_t size);

/* How long the row's record is, or 0 if SQLite allows none: it has no columns, or it would be over 1,000,000,000 bytes. */
SQLITE4_API size_t sqlite4_row_size(const sqlite4_row *row);

/* Writes the row's record to the start of the bytes. Returns its length, or 0 if it has none or there is no room. */
SQLITE4_API size_t sqlite4_row_write(const sqlite4_row *row, uint8_t *SQLITE4_NULLABLE bytes, size_t size);

/* ---- Databases */

typedef struct sqlite4_database sqlite4_database;

/* How a call ended. The numbers are those of SQLITE_OK, SQLITE_IOERR, SQLITE_CORRUPT, SQLITE_CANTOPEN, SQLITE_MISUSE,
** SQLITE_NOTADB, SQLITE_ROW, SQLITE_DONE, SQLITE_READONLY_RECOVERY and SQLITE_READONLY_ROLLBACK. */
enum {
  SQLITE4_OK = 0,
  SQLITE4_IOERR = 10,      /* The file can't be read. */
  SQLITE4_CORRUPT = 11,    /* The file is damaged. */
  SQLITE4_CANTOPEN = 14,   /* There is no such file, or it may not be read. */
  SQLITE4_MISUSE = 21,     /* The key of a search is no record, or has too many columns. */
  SQLITE4_NOTADB = 26,     /* The file isn't a database. */
  SQLITE4_ROW = 100,       /* There may be more rows. */
  SQLITE4_DONE = 101,      /* There are no more rows. */
  SQLITE4_HAS_LOG = 264,   /* A -wal file beside the database has changes that this library can't read yet. */
  SQLITE4_HAS_JOURNAL = 776 /* A -journal file beside it has a transaction to take back, which SQLite has to do. */
};

/* Opens a database file to read it. The path is UTF-8 without a zero at its end. If it can't, it returns NULL. The caller
** frees the database with sqlite4_database_free, which also takes NULL. */
SQLITE4_API sqlite4_database *SQLITE4_NULLABLE sqlite4_database_open(const uint8_t *SQLITE4_NULLABLE path, size_t path_size,
  uint32_t *status);
SQLITE4_API void sqlite4_database_free(sqlite4_database *SQLITE4_NULLABLE database);

/* One of the numbers in the file's header: 0 is how many free pages there are, 1 the schema's version, 2 the file's
** format, 5 the encoding of texts, 6 the user's version, 8 the application's. An empty file has zeros. Returns -1 if the
** file can't be read, or if `which` is over 15. */
SQLITE4_API int64_t sqlite4_database_number(sqlite4_database *database, uint32_t which);

/* ---- The rows of a table, many at once */

typedef struct sqlite4_rows sqlite4_rows;

/* Starts to read the first `columns` of each row of the table whose tree has this root page. The table that lists all
** others has the root 1. The caller frees the rows with sqlite4_rows_free, which also takes NULL. */
SQLITE4_API sqlite4_rows *sqlite4_rows_new(const sqlite4_database *database, uint32_t root, size_t columns);
SQLITE4_API void sqlite4_rows_free(sqlite4_rows *SQLITE4_NULLABLE rows);

/* The same for a table WITHOUT ROWID. Its tree is that of an index, and has the columns of the primary key first. Each
** rowid is then 0. It also reads the entries of any other index. */
SQLITE4_API sqlite4_rows *sqlite4_rows_entries(const sqlite4_database *database, uint32_t root, size_t columns);

/* Reads the next rows, in place of the last ones, until they take `enough` bytes. That is at least one row if there is
** one. Returns SQLITE4_ROW if there may be more, SQLITE4_DONE after the last row, and SQLITE4_CORRUPT or SQLITE4_IOERR if
** it can't go on. It gives the rows before that point in each case. `database` is the one that sqlite4_rows_new got. */
SQLITE4_API uint32_t sqlite4_rows_read(sqlite4_rows *rows, sqlite4_database *database, size_t enough);

/* Goes to the row with this rowid, so that sqlite4_rows_read gives it next, and then those behind it. Returns SQLITE4_ROW
** if the table has it. If not, it returns SQLITE4_DONE, and the rows with larger rowids are next. This is for rows of
** sqlite4_rows_new, at any time and any number of times. */
SQLITE4_API uint32_t sqlite4_rows_from(sqlite4_rows *rows, sqlite4_database *database, int64_t rowid);

/* Gets ready to find rows by the index with the root `index`, in the table with the root `table`. If `table` is 0, the
** rows are the entries of the index itself, as for a table WITHOUT ROWID. Each byte of `orders` says how the index sorts
** one of its columns, for as many of them as a search may compare: twice the collation, 0 BINARY, 1 NOCASE or 2 RTRIM, and
** 1 more if it is descending. Returns NULL if a byte is over 5. There are no rows before the first sqlite4_rows_equal.
**
** NOCASE and RTRIM are only for databases whose texts are UTF-8. In others, SQLite compares by the UTF-8 of a text, and this
** library by its bytes in the file, which is the same only for BINARY. */
SQLITE4_API sqlite4_rows *SQLITE4_NULLABLE sqlite4_rows_found(const sqlite4_database *database, uint32_t index,
  uint32_t table, size_t columns, const uint8_t *SQLITE4_NULLABLE orders, size_t orders_size);

/* Goes to the rows whose entries in the index start with these values, so that sqlite4_rows_read gives them, and no others.
** The key is a record, as sqlite4_row_write makes it, and has at most as many columns as there are orders. Its texts have
** the encoding of the database. NULL equals NULL here. Returns SQLITE4_ROW, also if there is no such row, or else
** SQLITE4_CORRUPT, SQLITE4_IOERR or SQLITE4_MISUSE. This is for rows of sqlite4_rows_found, any number of times. */
SQLITE4_API uint32_t sqlite4_rows_equal(sqlite4_rows *rows, sqlite4_database *database,
  const uint8_t *SQLITE4_NULLABLE key, size_t key_size);

/* The rows that were read last. They stay until the next call of a function that gets the rows without const.
**
** Each row is its rowid as an integer, then `columns` values, and at last an integer: how many of those the file has. The
** others are NULL. SQLite gives a column's default for them, since the column is newer than the row.
**
** For each value there are two numbers. The first is 8 times the value's size in bytes, plus its kind, such as
** SQLITE4_TEXT. The second one is the integer, or the bits of the real. For a text or a blob, it is where its bytes start
** in what sqlite4_rows_bytes gives. For NULL it is 0. */
SQLITE4_API const int64_t *sqlite4_rows_numbers(const sqlite4_rows *rows, size_t *count);
SQLITE4_API const uint8_t *sqlite4_rows_bytes(const sqlite4_rows *rows, size_t *size);

/* ---- The columns of a table, and its indexes */

typedef struct sqlite4_columns sqlite4_columns;

/* Reads what a CREATE TABLE statement says of the columns. It takes the text that the table with the root 1 has in its
** fifth column, so SQLite has accepted it, but as UTF-8 in each database. Returns NULL if it is no such statement. The
** caller frees the columns with sqlite4_columns_free, which also takes NULL. */
SQLITE4_API sqlite4_columns *SQLITE4_NULLABLE sqlite4_columns_new(const uint8_t *SQLITE4_NULLABLE sql, size_t sql_size);
SQLITE4_API void sqlite4_columns_free(sqlite4_columns *SQLITE4_NULLABLE columns);

/* 1 if the table is WITHOUT ROWID, so that only sqlite4_rows_entries can read it, plus 2 if it is STRICT. */
SQLITE4_API uint32_t sqlite4_columns_options(const sqlite4_columns *columns);

/* Six values for each column, in the form that sqlite4_rows_numbers has. They stay until the columns are freed.
**
**   - its name, as a text
**   - its type, as a text, which is empty if it has none
**   - its affinity, as an integer: 65 BLOB, 66 TEXT, 67 NUMERIC, 68 INTEGER, 69 REAL
**   - an integer that is the sum of these: 1 if it is NOT NULL; 2 if it is another name for the rowid, and rows have NULL
**     in its place; 4 if it is generated and the rows don't have it at all; 8 if it is generated and they do; 16 if it
**     belongs to the primary key; and 32 times its collation: 0 BINARY, 1 NOCASE, 2 RTRIM, 3 one that isn't SQLite's own
**   - the kind of its default, as an integer: 0 NULL or none, 1 a number, 2 a text, 3 a blob, 4 another expression
**   - its default, as a text: the number with its sign, the text itself, or the digits of the blob */
SQLITE4_API const int64_t *sqlite4_columns_numbers(const sqlite4_columns *columns, size_t *count);
SQLITE4_API const uint8_t *sqlite4_columns_bytes(const sqlite4_columns *columns, size_t *size);

/* Reads a CREATE INDEX statement of the same table, and adds that index to those that are known. Returns false if it isn't
** one, or if the index is no help: it doesn't have all rows, or sorts by something else than columns. */
SQLITE4_API bool sqlite4_columns_add_index(sqlite4_columns *columns, const uint8_t *SQLITE4_NULLABLE sql, size_t sql_size);

/* The known indexes, one after the other. An index is twice the number of columns that it sorts by, and 1 more if it is for
** the primary key. Then come these columns: 8 times the column's place in the table, twice the collation, and 1 more if
** it is descending. SQLite only heeds that last one if the file's format is 4, and else each column is ascending.
**
** First come the indexes that SQLite makes itself for a PRIMARY KEY or UNIQUE. For a table with the name `x` it calls them
** sqlite_autoindex_x_1, sqlite_autoindex_x_2 and so on. In a table WITHOUT ROWID, the one for the primary key is the table
** itself. The numbers stay until the next sqlite4_columns_add_index, or until the columns are freed. */
SQLITE4_API const int64_t *sqlite4_columns_indexes(const sqlite4_columns *columns, size_t *count);

#ifdef __cplusplus
}
#endif
#ifdef __clang__
#pragma clang assume_nonnull end
#endif
#endif
