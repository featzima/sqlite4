/* The commands of tests/codec, done through the C interface. tests/codec/run.sh compares its answers with SQLite's.
** tables.c, beside this file, has those of tests/tables.
**
** Other tests: `threads COUNT [DATABASE]` starts four times as many threads, each of which lives for a few calls. In
** `late-calls COUNT` they also call the library when they have nearly ended. `nulls` passes pointers that are NULL.
*/
#include "sqlite4.h"
#include "tables.h"
#include <math.h>
#include <pthread.h>
#include <sys/resource.h>

typedef uint8_t u8;
typedef uint64_t u64;
typedef int64_t i64;

#include <stdio.h>
#include <stdlib.h>
static void fail(const char *what){
  fprintf(stderr, "capi codec: %s\n", what);
  exit(1);
}

#include "../codec/lines.h"

/* ---- One line for each line */

/* A copy with nothing around it, so that a checked build notices if the library reads or writes behind it. */
static Bytes exactly(Bytes bytes){
  Bytes copy = { malloc(bytes.size), bytes.size };
  memcpy(copy.at, bytes.at, bytes.size);
  free(bytes.at);
  return copy;
}

static void read_varints(void){
  char *z;
  while( (z = line())!=0 ){
    Bytes bytes = exactly(unhex(&z));
    uint64_t value;
    size_t used = sqlite4_varint_read(bytes.at, bytes.size, &value);
    if( used==0 ) printf("short\n");
    else printf("%llu %zu\n", (unsigned long long)value, used);
    free(bytes.at);
  }
}

static void write_varints(void){
  char *z;
  while( (z = line())!=0 ){
    u8 bytes[9];
    u64 value = strtoull(z, 0, 10);
    size_t size = sqlite4_varint_write(bytes, 9, value);
    if( sqlite4_varint_write(bytes, size-1, value)!=0 ) fail("an integer was written without room");
    hex(bytes, (int)size);
    putchar('\n');
  }
}

static void print_column(const sqlite4_row *row, size_t i){
  uint32_t kind = sqlite4_row_kind(row, i);
  size_t size;
  const u8 *bytes = sqlite4_row_bytes(row, i, &size);
  double number = sqlite4_row_real(row, i);
  u64 bits;
  switch( kind ){
    case SQLITE4_NULL: fprintf(out, "n"); break;
    case SQLITE4_INTEGER: fprintf(out, "i%lld", (long long)sqlite4_row_integer(row, i)); break;
    case SQLITE4_REAL:
      memcpy(&bits, &number, 8);
      fprintf(out, "r%016llx", (unsigned long long)bits);
      break;
    case SQLITE4_TEXT: fprintf(out, "t"); hex(bytes, (int)size); break;
    case SQLITE4_BLOB: fprintf(out, "b"); hex(bytes, (int)size); break;
    default: fail("no such kind of column");
  }
  if( kind!=SQLITE4_TEXT && kind!=SQLITE4_BLOB && size!=0 ) fail("a number has bytes");
  if( kind!=SQLITE4_INTEGER && sqlite4_row_integer(row, i)!=0 ) fail("another kind has an integer");
  if( kind!=SQLITE4_REAL && number!=0 ) fail("another kind has a real");
}

static void read_rows(void){
  sqlite4_row *row = sqlite4_row_new();
  char *z;
  while( (z = line())!=0 ){
    size_t wanted = strtoul(z, &z, 10), i, columns;
    Bytes record;
    z++;
    record = exactly(unhex(&z));
    if( sqlite4_row_read(row, record.at, record.size, wanted) ){
      columns = sqlite4_row_columns(row);
      for(i=0; i<columns; i++){
        if( i ) putchar(' ');
        print_column(row, i);
      }
      if( sqlite4_row_kind(row, columns)!=SQLITE4_NULL ) fail("a column behind the last isn't NULL");
      putchar('\n');
    }else{
      if( sqlite4_row_columns(row)!=0 ) fail("a damaged row has columns");
      printf("damaged\n");
    }
    free(record.at);
  }
  sqlite4_row_free(row);
}

static void add_cell(sqlite4_row *row, Cell *column){
  double number;
  switch( column->kind ){
    case 'n': sqlite4_row_add_null(row); break;
    case 'i': sqlite4_row_add_integer(row, column->number); break;
    case 'r':
      memcpy(&number, &column->number, 8);
      sqlite4_row_add_real(row, number);
      break;
    case 't': sqlite4_row_add_text(row, column->bytes.at, column->bytes.size); break;
    default: sqlite4_row_add_blob(row, column->bytes.at, column->bytes.size);
  }
}

static void write_rows(void){
  static Cell columns[MOST_COLUMNS];
  sqlite4_row *row = sqlite4_row_new();
  char *z;
  while( (z = line())!=0 ){
    int n = parse_row(z, columns), i;
    size_t size;
    u8 *record;
    sqlite4_row_clear(row);
    for(i=0; i<n; i++) add_cell(row, &columns[i]);
    size = sqlite4_row_size(row);
    record = malloc(size);
    if( sqlite4_row_write(row, record, size-1)!=0 ) fail("a row was written without room");
    if( sqlite4_row_write(row, record, size)!=size ) fail("a row has two sizes");
    hex(record, (int)size);
    putchar('\n');
    free(record);
    for(i=0; i<n; i++) free(columns[i].bytes.at);
  }
  sqlite4_row_free(row);
}

/* Whether a row of one blob with this many bytes can be written. */
static void longest(int size){
  sqlite4_row *row = sqlite4_row_new();
  u8 *blob = calloc(1, size), *record;
  size_t written;
  sqlite4_row_add_blob(row, blob, size);
  written = sqlite4_row_size(row);
  if( written==0 ){ printf("too long\n"); return; }
  record = malloc(written);
  printf("%zu bytes\n", sqlite4_row_write(row, record, written));
}

/* ---- The same work many times, for bench/phase1.py */

static void time_read_varints(int times){
  Records records = gather(0);
  u64 sum = 0;
  int round, i;
  for(round=0; round<times; round++){
    for(i=0; i<records.count; i++){
      uint64_t value;
      sum += sqlite4_varint_read(records.all[i].at, records.all[i].size, &value);
      sum += value;
    }
  }
  printf("%llu\n", (unsigned long long)sum);
}

static void time_write_varints(int times){
  u64 *values = 0, sum = 0;
  int count = 0, room = 0, round, i;
  u8 *bytes;
  char *z;
  while( (z = line())!=0 ){
    if( count==room ) values = realloc(values, (room = room*2+1000)*sizeof(u64));
    values[count++] = strtoull(z, 0, 10);
  }
  bytes = malloc(count*(size_t)9+1);
  for(round=0; round<times; round++){
    size_t size = 0;
    for(i=0; i<count; i++) size += sqlite4_varint_write(bytes+size, count*(size_t)9-size, values[i]);
    sum += size + bytes[size/2];
  }
  printf("%llu\n", (unsigned long long)sum);
}

static void time_read_rows(int times){
  Records records = gather(1);
  sqlite4_row *row = sqlite4_row_new();
  u64 sum = 0;
  int round, i;
  for(round=0; round<times; round++){
    for(i=0; i<records.count; i++){
      size_t n, k, size;
      double number;
      u64 bits;
      if( !sqlite4_row_read(row, records.all[i].at, records.all[i].size, records.wanted) ) fail("a damaged row");
      n = sqlite4_row_columns(row);
      for(k=0; k<n; k++){
        switch( sqlite4_row_kind(row, k) ){
          case SQLITE4_INTEGER: sum += (u64)sqlite4_row_integer(row, k); break;
          case SQLITE4_REAL:
            number = sqlite4_row_real(row, k);
            memcpy(&bits, &number, 8);
            sum += bits;
            break;
          case SQLITE4_NULL: sum += 1; break;
          default: sqlite4_row_bytes(row, k, &size); sum += size;
        }
      }
    }
  }
  printf("%llu\n", (unsigned long long)sum);
}

/* The rows are ready before the clock counts, as they are for SQLite's side and for tests/codec. */
static void time_write_rows(int times){
  static Cell columns[MOST_COLUMNS];
  static sqlite4_row *rows[MOST_COLUMNS];
  int count = 0, n = 0, i, k, round;
  size_t size = 0, room = 1<<20;
  u8 *record = malloc(room);
  char *z;
  while( (z = line())!=0 ){
    int more = parse_row(z, columns+n);
    rows[count] = sqlite4_row_new();
    for(k=0; k<more; k++) add_cell(rows[count], &columns[n+k]);
    n += more;
    count++;
  }
  for(round=0; round<times; round++){
    for(i=0; i<count; i++) size = sqlite4_row_write(rows[i], record, room);
  }
  printf("%zu\n", size);
}

/* ---- Pointers that are NULL */

/* Without a number, only those that may be. Each number is a call with one that mustn't be, which ends the program. The
** file /dev/null is a database without tables, like any empty file. */
static void nulls(int which){
  static const u8 path[] = "/dev/null";
  sqlite4_row *volatile no_row = 0, *row = sqlite4_row_new();
  u8 *volatile no_bytes = 0;
  size_t *volatile no_size = 0;
  uint64_t *volatile no_value = 0, value;
  uint32_t *volatile no_status = 0, status = 1;
  sqlite4_database *volatile no_database = 0, *database = sqlite4_database_open(path, 9, &status);
  sqlite4_rows *volatile no_rows = 0, *rows = 0, *found = 0;
  sqlite4_columns *volatile no_columns = 0, *columns = sqlite4_columns_new((const u8*)"CREATE TABLE t(a)", 17);
  u8 bytes[9] = {0};
  if( database==0 || status!=SQLITE4_OK ) fail("an empty database can't be opened");
  if( columns==0 ) fail("a table without columns");
  rows = sqlite4_rows_new(database, 1, 2);
  found = sqlite4_rows_found(database, 1, 0, 2, no_bytes, 0);
  switch( which ){
    case 1: sqlite4_varint_read(no_bytes, 1, &value); break;
    case 2: sqlite4_varint_read(bytes, 9, no_value); break;
    case 3: sqlite4_varint_write(no_bytes, 9, 1); break;
    case 4: sqlite4_row_columns(no_row); break;
    case 5: sqlite4_row_read(no_row, bytes, 9, 1); break;
    case 6: sqlite4_row_read(row, no_bytes, 9, 1); break;
    case 7: sqlite4_row_bytes(row, 0, no_size); break;
    case 8: sqlite4_row_add_text(row, no_bytes, 1); break;
    case 9: sqlite4_row_write(no_row, bytes, 9); break;
    case 10: sqlite4_database_open(no_bytes, 9, &status); break;
    case 11: sqlite4_database_open(path, 9, no_status); break;
    case 12: sqlite4_database_number(no_database, 1); break;
    case 13: sqlite4_rows_new(no_database, 1, 2); break;
    case 14: sqlite4_rows_read(no_rows, database, 9); break;
    case 15: sqlite4_rows_read(rows, no_database, 9); break;
    case 16: sqlite4_rows_numbers(no_rows, &(size_t){0}); break;
    case 17: sqlite4_rows_numbers(rows, no_size); break;
    case 18: sqlite4_rows_bytes(rows, no_size); break;
    case 19: sqlite4_rows_entries(no_database, 1, 2); break;
    case 20: sqlite4_rows_from(no_rows, database, 1); break;
    case 21: sqlite4_rows_from(rows, no_database, 1); break;
    case 22: sqlite4_rows_found(no_database, 1, 0, 2, bytes, 1); break;
    case 23: sqlite4_rows_found(database, 1, 0, 2, no_bytes, 1); break;
    case 24: sqlite4_rows_equal(no_rows, database, bytes, 1); break;
    case 25: sqlite4_rows_equal(found, no_database, bytes, 1); break;
    case 26: sqlite4_rows_equal(found, database, no_bytes, 1); break;
    case 27: sqlite4_columns_add_index(no_columns, bytes, 1); break;
    case 28: sqlite4_columns_add_index(columns, no_bytes, 1); break;
    case 29: sqlite4_columns_indexes(no_columns, &(size_t){0}); break;
    case 30: sqlite4_columns_indexes(columns, no_size); break;
  }
  if( sqlite4_varint_read(no_bytes, 0, &value)!=0 ) fail("an integer was read from nothing");
  if( sqlite4_varint_write(no_bytes, 0, 1)!=0 ) fail("an integer was written to nothing");
  if( sqlite4_row_read(row, no_bytes, 0, 1) ) fail("a row was read from nothing");
  if( sqlite4_row_size(row)!=0 || sqlite4_row_write(row, no_bytes, 0)!=0 ) fail("a row without columns has a record");
  sqlite4_row_add_text(row, no_bytes, 0);
  sqlite4_row_add_blob(row, no_bytes, 0);
  if( sqlite4_row_write(row, bytes, 9)!=3 || memcmp(bytes, "\003\015\014", 3)!=0 ) fail("empty texts and blobs");
  sqlite4_row_free(row);
  sqlite4_row_free(no_row);
  if( sqlite4_rows_read(rows, database, 9)!=SQLITE4_DONE ) fail("an empty database has rows");
  if( sqlite4_rows_from(rows, database, 1)!=SQLITE4_DONE ) fail("an empty database has a row");
  if( sqlite4_rows_found(database, 1, 0, 2, (const u8*)"\006", 1)!=0 ) fail("an order that there isn't");
  /* No bytes are no record. Its zero stands for no values, which all entries start with. More values than orders are wrong. */
  if( sqlite4_rows_equal(found, database, no_bytes, 0)!=SQLITE4_MISUSE ) fail("a key without a record");
  if( sqlite4_rows_equal(found, database, (const u8*)"\000", 1)!=SQLITE4_ROW ) fail("a key without values");
  if( sqlite4_rows_read(found, database, 9)!=SQLITE4_DONE ) fail("an empty database has entries");
  if( sqlite4_rows_equal(found, database, (const u8*)"\002\010", 2)!=SQLITE4_MISUSE ) fail("a key with too many values");
  if( sqlite4_rows_from(found, database, 1)!=SQLITE4_IOERR || sqlite4_rows_equal(rows, database, (const u8*)"\000", 1)!=SQLITE4_IOERR ){
    fail("a search by the wrong kind of rows");
  }
  if( sqlite4_columns_add_index(columns, no_bytes, 0) ) fail("an index without a text");
  sqlite4_columns_free(columns);
  sqlite4_columns_free(no_columns);
  sqlite4_database_free(database);
  sqlite4_database_free(no_database);
  sqlite4_rows_free(rows);
  sqlite4_rows_free(found);
  sqlite4_rows_free(no_rows);
  if( sqlite4_database_open(no_bytes, 0, &status)!=0 || status!=SQLITE4_CANTOPEN ) fail("a file without a name");
  if( sqlite4_database_open((const u8*)"/dev/null\0", 10, &status)!=0 || status!=SQLITE4_CANTOPEN ) fail("a zero in a path");
  printf("NULL is fine for no bytes\n");
}

/* ---- Threads that the library didn't start */

static const char *database_for_threads;

/* Writes and reads rows, and frees the row that the thread before it left. */
static void *live_shortly(void *left){
  static const u8 text[100] = "a text that every row has";
  sqlite4_row *rows[20], *read = sqlite4_row_new();
  u8 record[200];
  int i, k;
  sqlite4_row_free(left);
  for(i=0; i<20; i++){
    rows[i] = sqlite4_row_new();
    for(k=0; k<=i; k++) sqlite4_row_add_integer(rows[i], i*k);
    sqlite4_row_add_text(rows[i], text, i);
  }
  for(i=0; i<20; i++){
    size_t size = sqlite4_row_write(rows[i], record, sizeof record), found;
    if( size==0 || !sqlite4_row_read(read, record, size, 100) ) fail("a thread's row was lost");
    if( sqlite4_row_columns(read)!=(size_t)i+2 ) fail("a thread's row lost columns");
    for(k=0; k<=i; k++) if( sqlite4_row_integer(read, k)!=i*k ) fail("a thread's number changed");
    if( memcmp(sqlite4_row_bytes(read, i+1, &found), text, i)!=0 || found!=(size_t)i ) fail("a thread's text changed");
    if( i>0 ) sqlite4_row_free(rows[i]);
  }
  sqlite4_row_free(read);
  if( database_for_threads ) read_first_table(database_for_threads);
  return rows[0];
}

/* The most memory that this program has had, in KiB */
static long most_memory(void){
  struct rusage usage;
  getrusage(RUSAGE_SELF, &usage);
#ifdef __APPLE__
  return usage.ru_maxrss/1024;
#else
  return usage.ru_maxrss;
#endif
}

#define AT_ONCE 4

/* The destructors of C++'s thread_local objects, the last first */
#ifdef __APPLE__
extern void _tlv_atexit(void (*)(void*), void*);
#define at_thread_end(run, argument) _tlv_atexit(run, argument)
#else
extern int __cxa_thread_atexit_impl(void (*)(void*), void*, void*);
extern void *__dso_handle __attribute__((visibility("hidden")));  /* tells which module the destructor is in */
#define at_thread_end(run, argument) __cxa_thread_atexit_impl(run, argument, &__dso_handle)
#endif

static void call_once_more(void *left){ sqlite4_row_free(live_shortly(left)); }

/* Calls the library, and again twice when it has already cleaned up after this thread: from the destructor of an
** object that is older than the first call, and from the destructor of a key, which runs after all of those. */
static pthread_key_t last;
static void *live_on(void *left){
  at_thread_end(call_once_more, left);
  pthread_setspecific(last, live_shortly(0));
  return 0;
}

/* How many bytes each thread may leave behind. The sanitizers keep notes about each thread, and freed memory for a while.
** The emulator that runs 32-bit ARM keeps over 20 KiB of each thread, also of one that never calls the library. */
#ifndef __has_feature
#define __has_feature(name) 0
#endif
#if __has_feature(address_sanitizer) || __has_feature(thread_sanitizer) || defined(__arm__)
#define MOST_LEFT (1<<20)
#else
#define MOST_LEFT 64
#endif

static int compare(const void *a, const void *b){ return (*(const long*)a>*(const long*)b)-(*(const long*)a<*(const long*)b); }

/* The most memory that a program needs at one time also jumps by chance, by up to 4 MB if the computer is busy. A leak
** shows in every part of a run. So after the first part, in which the program grows to its normal size, there are nine
** more, and the middle one of them counts. */
#define PARTS 9
static void threads(int count, void *(*live)(void*)){
  void *left[AT_ONCE] = {0};
  long grown[PARTS] = {0}, most = (long)(count/(PARTS+1))*AT_ONCE*MOST_LEFT/1024, first = 0;
  int part, i, k, all = 0;
  for(part=-1; part<PARTS; part++){
    long before = most_memory();
    for(i=0; i<count/(PARTS+1); i++){
      pthread_t at_once[AT_ONCE];
      for(k=0; k<AT_ONCE; k++) if( pthread_create(&at_once[k], 0, live, left[k])!=0 ) fail("no thread");
      for(k=0; k<AT_ONCE; k++) pthread_join(at_once[k], &left[(k+1)%AT_ONCE]);
      all += AT_ONCE;
    }
    if( part<0 ) first = most_memory();
    else grown[part] = most_memory()-before;
    if( first && most_memory()-first>8*PARTS*most ) break;  /* This would take all memory before long. */
  }
  printf("%d threads took %ld KiB more memory", all, most_memory()-first);
  if( part==PARTS ) qsort(grown, PARTS, sizeof *grown, compare);
  printf(", and the middle one of %d equal parts %ld KiB\n", PARTS, grown[PARTS/2]);
  if( part<PARTS || grown[PARTS/2]>most ) fail("the threads leave memory behind");
  for(k=0; k<AT_ONCE; k++) sqlite4_row_free(left[k]);
}

static void late_calls(int count){
  pthread_key_create(&last, call_once_more);
  threads(count, live_on);
}
static void short_threads(int count){ threads(count, live_shortly); }

static const struct Command { const char *name; void (*each)(void); void (*with)(int); int reads; } commands[] = {
  {"read-varints", read_varints, 0, 1}, {"write-varints", write_varints, 0, 1},
  {"read-rows", read_rows, 0, 1}, {"write-rows", write_rows, 0, 1},
  {"time-read-varints", 0, time_read_varints, 1}, {"time-write-varints", 0, time_write_varints, 1},
  {"time-read-rows", 0, time_read_rows, 1}, {"time-write-rows", 0, time_write_rows, 1},
  {"longest", 0, longest, 0}, {"threads", 0, short_threads, 0}, {"late-calls", 0, late_calls, 0}, {"nulls", 0, nulls, 0},
};

int main(int argc, char **argv){
  size_t i;
  out = stdout;
  if( argc>1 && run_on_tables(argc, argv) ) return 0;
  if( argc>3 ) database_for_threads = argv[3];
  for(i=0; i<sizeof commands/sizeof *commands; i++){
    const struct Command *command = &commands[i];
    if( argc<2 || strcmp(argv[1], command->name)!=0 ) continue;
    if( command->reads ) read_input();
    if( command->each ) command->each();
    else command->with(argc>2 ? atoi(argv[2]) : 0);
    return 0;
  }
  fail("no such command");
}
