/* sqlite4.h: what this library offers to C, Swift and Kotlin so far, which is SQLite's rows as bytes.
**
** Behind each function stands one of crates/capi/src/lib.rt with the same name, which is proven to be right for all
** arguments. No proof sees the callers, so these are their duties:
**
**   - A pointer with a size points to that many bytes, and nobody changes them during the call. It may be NULL if the
**     size is 0. Memory that a function writes to overlaps nothing else that it was given.
**   - A row doesn't copy texts and blobs. The record that sqlite4_row_read was given, and the bytes that were given to
**     sqlite4_row_add_text and sqlite4_row_add_blob, stay as they are until the row is cleared, read again or freed.
**   - Only one thread at a time uses a row. Any thread may be the next, and different rows are independent.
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

#ifdef __cplusplus
}
#endif
#ifdef __clang__
#pragma clang assume_nonnull end
#endif
#endif
