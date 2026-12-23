/* The commands `values`, `show`, `lookups`, `show-lookups`, `time-values` and `time-lookups` of tests/tables/sqlite.c, done
** through the C interface, and `columns` of tests/sql/sqlite.c, but that one takes the texts that SQLite stored.
**
** It gives as many rows at once as fit in ENOUGH bytes. That must not make a difference, so SQLite's side ignores it.
*/
#include "sqlite4.h"
#include "tables.h"
#include <stdio.h>
#include <stdlib.h>

static void fail(const char *what){
  fprintf(stderr, "capi tables: %s\n", what);
  exit(1);
}

#include "../sql/columns.h"
#include "../tables/values.h"

static const char *why(uint32_t status){
  switch( status ){
    case SQLITE4_DONE: return "end";
    case SQLITE4_CORRUPT: return "damaged";
    case SQLITE4_IOERR: return "failed";
    case SQLITE4_CANTOPEN: return "can't open";
    case SQLITE4_NOTADB: return "not a database";
    case SQLITE4_HAS_JOURNAL: return "has a journal";
    case SQLITE4_HAS_LOG: return "has a log";
    default: fail("a status that the header doesn't have"); return 0;
  }
}

/* The path is a copy with nothing behind it, so that a checked build notices if the library reads on. */
static sqlite4_database *open_database(const char *path, uint32_t *status){
  size_t size = strlen(path);
  uint8_t *copy = malloc(size);
  sqlite4_database *database;
  memcpy(copy, path, size);
  *status = 12345;
  database = sqlite4_database_open(copy, size, status);
  free(copy);
  if( (database!=0)!=(*status==SQLITE4_OK) ) fail("the status doesn't fit the result");
  return database;
}

/* Hands on the rows that were read last. */
static void take_rows(Answer *answer, const sqlite4_rows *rows, size_t columns, size_t enough, uint32_t status){
  size_t count, size, i, k, wide = 2*(columns+2), before = 0;
  const int64_t *numbers = sqlite4_rows_numbers(rows, &count);
  const uint8_t *bytes = sqlite4_rows_bytes(rows, &size);
  if( (uintptr_t)numbers%sizeof(int64_t)!=0 ) fail("no integer can have this address");
  if( count%wide!=0 ) fail("a row isn't whole");
  if( status==SQLITE4_ROW && (count==0 || (count<enough/8 && size<enough)) ) fail("it stopped too early");
  for(i=0; i<count; i+=wide){
    if( i>0 && (i>=enough/8 || before>=enough) ) fail("it went on after it had enough");
    if( (numbers[i]&7)!=SQLITE4_INTEGER ) fail("a rowid isn't an integer");
    add_rowid(answer, numbers[i+1]);
    for(k=2; k<wide-2; k+=2){
      int64_t length = numbers[i+k]>>3, number = numbers[i+k+1];
      switch( numbers[i+k]&7 ){
        case SQLITE4_INTEGER: add_value(answer, 'i', number, 0, length); break;
        case SQLITE4_REAL: add_value(answer, 'r', number, 0, length); break;
        case SQLITE4_NULL: add_value(answer, 'n', number, 0, length); break;
        case SQLITE4_TEXT: case SQLITE4_BLOB:
          if( number!=(int64_t)before || length<0 || (uint64_t)length>size-before ) fail("bytes in the wrong place");
          add_value(answer, (numbers[i+k]&7)==SQLITE4_TEXT ? 't' : 'b', 0, bytes+before, length);
          before += (size_t)length;
          break;
        default: fail("no such kind of value");
      }
    }
    if( numbers[i+k]!=SQLITE4_INTEGER ) fail("the number of columns isn't an integer");
    end_row(answer, numbers[i+k+1]);
  }
  if( before!=size ) fail("bytes that no value has");
}

static void tables(const char *path, int show, size_t columns, size_t enough){
  const char *name = strrchr(path, '/');
  uint32_t status, i;
  sqlite4_database *database = open_database(path, &status);
  unsigned root, last;
  int is_index;
  name = name ? name+1 : path;
  if( database==0 ){
    fprintf(out, "%s: %s\n", name, why(status));
    return;
  }
  fprintf(out, "%s:", name);
  for(i=0; i<16; i++) fprintf(out, " %lld", (long long)sqlite4_database_number(database, i));
  putc('\n', out);
  if( sqlite4_database_number(database, 16)!=-1 ) fail("the header has too many numbers");
  last = last_root(path);
  for(root=0; root<=last; root++) for(is_index=0; is_index<2; is_index++){
    sqlite4_rows *rows = is_index ? sqlite4_rows_entries(database, root, columns) : sqlite4_rows_new(database, root, columns);
    Answer answer;
    size_t count, size;
    sqlite4_rows_numbers(rows, &count);
    sqlite4_rows_bytes(rows, &size);
    if( count!=0 || size!=0 ) fail("there are rows before the first call");
    begin_answer(&answer, root, show);
    do{
      status = sqlite4_rows_read(rows, database, enough);
      take_rows(&answer, rows, columns, enough, status);
    }while( status==SQLITE4_ROW );
    end_answer(&answer, root, why(status));
    /* The end stays the end. Damage may be another one now, but there are no rows behind it. */
    if( sqlite4_rows_read(rows, database, enough)!=status ) fail("it goes on after its end");
    sqlite4_rows_numbers(rows, &count);
    if( count!=0 ) fail("it has rows after its end");
    sqlite4_rows_free(rows);
  }
  sqlite4_database_free(database);
}

/* Counts the rows that were read last, and adds up what they hold. */
static void add_up(const sqlite4_rows *rows, size_t columns, uint64_t *rows_read, uint64_t *total){
  size_t count, size, i, k, wide = 2*(columns+2);
  const int64_t *numbers = sqlite4_rows_numbers(rows, &count);
  const uint8_t *bytes = sqlite4_rows_bytes(rows, &size);
  uint64_t sum = 0;
  for(i=0; i<count; i+=wide){
    sum += (uint64_t)numbers[i+1];
    for(k=2; k<wide-2; k+=2){
      uint64_t length = (uint64_t)numbers[i+k]>>3, number = (uint64_t)numbers[i+k+1];
      switch( numbers[i+k]&7 ){
        case SQLITE4_INTEGER: case SQLITE4_REAL: sum += number; break;
        case SQLITE4_NULL: sum += 1; break;
        default: sum += length + (length ? bytes[number+length-1] : 0);
      }
    }
  }
  *rows_read += count/wide;
  *total += sum;
}

/* Opens a file and reads one of its tables, many times. */
static void time_values(const char *path, unsigned root, int times, size_t columns, size_t enough){
  uint64_t rows_read = 0, sum = 0;
  while( times-- ){
    uint32_t status;
    sqlite4_database *database = open_database(path, &status);
    sqlite4_rows *rows;
    if( database==0 ) fail(why(status));
    rows = sqlite4_rows_new(database, root, columns);
    do{
      status = sqlite4_rows_read(rows, database, enough);
      add_up(rows, columns, &rows_read, &sum);
    }while( status==SQLITE4_ROW );
    if( status!=SQLITE4_DONE ) fail(why(status));
    sqlite4_rows_free(rows);
    sqlite4_database_free(database);
  }
  fprintf(out, "%llu %llu\n", (unsigned long long)rows_read, (unsigned long long)sum);
}

/* ---- Lookups */

/* Rows that were made before, since many lookups can use the same ones. */
typedef struct Finder { Lookup it; sqlite4_rows *rows; struct Finder *next; } Finder;

static sqlite4_rows *prepare(Finder **finders, const sqlite4_database *database, const Lookup *it, size_t columns){
  Finder *one;
  for(one=*finders; one; one=one->next){
    if( one->it.by_rowid==it->by_rowid && one->it.table==it->table && one->it.index==it->index
     && one->it.orders_size==it->orders_size && memcmp(one->it.orders, it->orders, it->orders_size)==0 ) return one->rows;
  }
  one = malloc(sizeof *one);
  one->it = *it;
  if( it->by_rowid ) one->it.orders = (const uint8_t*)"";
  one->rows = it->by_rowid ? sqlite4_rows_new(database, it->table, columns)
    : sqlite4_rows_found(database, it->index, it->table, columns, it->orders, it->orders_size);
  if( one->rows==0 ) fail("no such order");
  one->next = *finders;
  *finders = one;
  return one->rows;
}

static void drop_finders(Finder *finders){
  while( finders ){
    Finder *one = finders;
    finders = one->next;
    sqlite4_rows_free(one->rows);
    free(one);
  }
}

static void no_rows_yet(const sqlite4_rows *rows){
  size_t count, size;
  sqlite4_rows_numbers(rows, &count);
  sqlite4_rows_bytes(rows, &size);
  if( count!=0 || size!=0 ) fail("a search leaves the last rows");
}

static void look_up(const char *path, const char *keys, size_t columns, size_t enough, long together, int show){
  uint32_t status;
  sqlite4_database *database = open_database(path, &status);
  Finder *finders = 0;
  size_t size;
  uint8_t *all = load_file(keys, &size);
  const uint8_t *z = all;
  long number, count = count_lookups(all, size);
  Answer answer;
  fprintf(out, "%s:", strrchr(path, '/') ? strrchr(path, '/')+1 : path);
  if( database==0 ){ fprintf(out, " %s", why(status)); count = 0; }
  putc('\n', out);
  for(number=0; number<count; number++){
    Lookup it;
    sqlite4_rows *rows;
    uint32_t found;
    z = next_lookup(z, &it);
    rows = prepare(&finders, database, &it, columns);
    begin_lookup(&answer, number, together, show);
    if( it.by_rowid ){
      /* The next row, whether it has this rowid or a larger one */
      found = sqlite4_rows_from(rows, database, it.rowid);
      no_rows_yet(rows);
      status = sqlite4_rows_read(rows, database, 0);
      take_rows(&answer, rows, columns, 0, status);
      if( found!=SQLITE4_ROW && found!=SQLITE4_DONE && found!=status ) fail("damage is forgotten");
      if( status==SQLITE4_ROW ) status = SQLITE4_DONE;
    }else{
      /* The key is a copy with nothing behind it, and it goes away before the rows are read. */
      uint8_t *key = malloc(it.key_size);
      memcpy(key, it.key, it.key_size);
      found = sqlite4_rows_equal(rows, database, key, it.key_size);
      free(key);
      no_rows_yet(rows);
      do{
        status = sqlite4_rows_read(rows, database, enough);
        take_rows(&answer, rows, columns, enough, status);
      }while( status==SQLITE4_ROW );
      if( found!=SQLITE4_ROW && found!=status ) fail("damage is forgotten");
    }
    end_lookup(&answer, number, count-1, together, it.by_rowid && found==SQLITE4_ROW, why(status), 1);
  }
  drop_finders(finders);
  sqlite4_database_free(database);
  free(all);
}

/* Opens a file and looks up all of the keys, many times. */
static void time_lookups(const char *path, const char *keys, int times, size_t columns){
  uint32_t status;
  sqlite4_database *database = open_database(path, &status);
  Finder *finders = 0;
  size_t size;
  uint8_t *all = load_file(keys, &size);
  uint64_t rows_read = 0, sum = 0;
  if( database==0 ) fail(why(status));
  while( times-- ){
    const uint8_t *z = all;
    while( z<all+size ){
      Lookup it;
      sqlite4_rows *rows;
      z = next_lookup(z, &it);
      rows = prepare(&finders, database, &it, columns);
      if( it.by_rowid ){
        status = sqlite4_rows_from(rows, database, it.rowid);
        if( status==SQLITE4_DONE ) continue;
        if( status!=SQLITE4_ROW ) fail(why(status));
        status = sqlite4_rows_read(rows, database, 0);
        add_up(rows, columns, &rows_read, &sum);
        if( status==SQLITE4_ROW ) status = SQLITE4_DONE;
      }else{
        if( sqlite4_rows_equal(rows, database, it.key, it.key_size)!=SQLITE4_ROW ) fail("a search failed");
        do{
          status = sqlite4_rows_read(rows, database, 65536);
          add_up(rows, columns, &rows_read, &sum);
        }while( status==SQLITE4_ROW );
      }
      if( status!=SQLITE4_DONE ) fail(why(status));
    }
  }
  drop_finders(finders);
  sqlite4_database_free(database);
  free(all);
  fprintf(out, "%llu %llu\n", (unsigned long long)rows_read, (unsigned long long)sum);
}

/* ---- What a CREATE TABLE says */

/* Prints the indexes whose numbers start at this place. Gives the place behind them. */
static size_t print_indexes(const sqlite4_columns *it, size_t place, int has_rowids){
  size_t count;
  const int64_t *numbers = sqlite4_columns_indexes(it, &count);
  if( place>count ) fail("numbers of indexes got lost");
  while( place<count ){
    size_t end = place+1+(size_t)(numbers[place]>>1);
    if( numbers[place]<2 || end>count ) fail("an index isn't whole");
    begin_index((numbers[place]&1) && !has_rowids);
    while( ++place<end ) print_sorted((int)(numbers[place]>>3), (int)(numbers[place]>>1)&3, (int)numbers[place]&1);
    end_index();
  }
  return place;
}

/* Says what the library reads in each text of a file: a table, or an index of the table before. A copy with nothing behind it
** shows if it reads on. */
static void columns(const char *path){
  FILE *file = fopen(path, "rb");
  char *all;
  size_t size, start, length, indexes = 0;
  sqlite4_columns *table = 0;
  if( file==0 || fseek(file, 0, SEEK_END)!=0 ) fail("can't read a file");
  size = (size_t)ftell(file);
  rewind(file);
  all = malloc(size+1);
  if( fread(all, 1, size, file)!=size ) fail("can't read a file");
  fclose(file);
  all[size] = 0;
  for(start=0; start<size; start+=length+1){
    uint8_t *copy;
    sqlite4_columns *it;
    const int64_t *numbers;
    const uint8_t *bytes, *part[3];
    size_t count, bytes_size, i, k, before = 0;
    length = strlen(all+start);
    copy = malloc(length ? length : 1);
    memcpy(copy, all+start, length);
    it = sqlite4_columns_new(copy, length);
    if( it==0 ){
      /* sqlite4_columns_add_index may move the numbers, but it leaves the columns alone. */
      if( length<8 || (copy[7]|32)=='t' || (copy[7]|32)=='v' || table==0 ) printf("no table");
      else if( sqlite4_columns_add_index(table, copy, length) ) indexes = print_indexes(table, indexes, !(sqlite4_columns_options(table)&1));
      else printf("no index");
      putchar('\n');
      free(copy);
      continue;
    }
    free(copy);
    sqlite4_columns_free(table);
    table = it;
    numbers = sqlite4_columns_numbers(it, &count);
    bytes = sqlite4_columns_bytes(it, &bytes_size);
    if( count%12!=0 ) fail("a column isn't whole");
    printf("%u", sqlite4_columns_options(it));
    for(i=0; i<count; i+=12){
      static const int kinds[6] = { SQLITE4_TEXT, SQLITE4_TEXT, SQLITE4_INTEGER, SQLITE4_INTEGER, SQLITE4_INTEGER, SQLITE4_TEXT };
      size_t sizes[3], texts = 0;
      for(k=0; k<6; k++){
        if( (numbers[i+2*k]&7)!=kinds[k] ) fail("a value of the wrong kind");
        if( kinds[k]!=SQLITE4_TEXT ) continue;
        sizes[texts] = (size_t)(numbers[i+2*k]>>3);
        if( numbers[i+2*k+1]!=(int64_t)before || sizes[texts]>bytes_size-before ) fail("bytes in the wrong place");
        part[texts] = bytes+before;
        before += sizes[texts++];
      }
      print_column(part[0], sizes[0], part[1], sizes[1], (int)numbers[i+5], (int)numbers[i+7], (int)numbers[i+9], part[2], sizes[2]);
    }
    if( before!=bytes_size ) fail("bytes that no value has");
    indexes = print_indexes(it, 0, !(sqlite4_columns_options(it)&1));
    putchar('\n');
  }
  sqlite4_columns_free(table);
  free(all);
}

void read_first_table(const char *path){
  uint32_t status;
  sqlite4_database *database = open_database(path, &status);
  sqlite4_rows *rows;
  size_t count, all = 0;
  if( database==0 ) fail(why(status));
  rows = sqlite4_rows_new(database, 1, 5);
  do{
    status = sqlite4_rows_read(rows, database, 100);
    sqlite4_rows_numbers(rows, &count);
    all += count;
  }while( status==SQLITE4_ROW );
  if( status!=SQLITE4_DONE ) fail(why(status));
  if( all==0 ) fail("the first table has no rows");
  sqlite4_database_free(database);
  sqlite4_rows_free(rows);
}

int run_on_tables(int argc, char **argv){
  int show = strcmp(argv[1], "show")==0, i;
  out = stdout;
  if( argc>4 && (show || strcmp(argv[1], "values")==0) ){
    for(i=4; i<argc; i++) tables(argv[i], show, strtoul(argv[2], 0, 10), strtoul(argv[3], 0, 10));
    return 1;
  }
  show = strcmp(argv[1], "show-lookups")==0;
  if( argc>6 && argc%2==1 && (show || strcmp(argv[1], "lookups")==0) ){
    for(i=5; i<argc; i+=2) look_up(argv[i], argv[i+1], strtoul(argv[2], 0, 10), strtoul(argv[3], 0, 10), atol(argv[4]), show);
    return 1;
  }
  if( argc==6 && strcmp(argv[1], "time-lookups")==0 ){
    time_lookups(argv[2], argv[3], atoi(argv[4]), strtoul(argv[5], 0, 10));
    return 1;
  }
  if( argc==3 && strcmp(argv[1], "columns")==0 ){
    columns(argv[2]);
    return 1;
  }
  if( (argc==6 || argc==7) && strcmp(argv[1], "time-values")==0 ){
    time_values(argv[2], (unsigned)atoi(argv[3]), atoi(argv[4]), strtoul(argv[5], 0, 10), argc==7 ? strtoul(argv[6], 0, 10) : 65536);
    return 1;
  }
  return 0;
}
