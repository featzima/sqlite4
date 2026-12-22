/* The commands of codec (src/main.rt, beside this file), done by SQLite's own code.
**
** SQLite has no public function for one row's bytes. So this includes its source, and builds small
** programs for its virtual machine by hand: rows are written by OP_MakeRecord and read by OP_Column,
** the instructions that every INSERT and SELECT runs.
*/
#include "sqlite3.c"
#include <stdio.h>

static sqlite3 *db;

static void fail(const char *what){
  fprintf(stderr, "sqlite codec: %s: %s\n", what, db ? sqlite3_errmsg(db) : "");
  exit(1);
}

/* ---- Input and output */

/* Room for the bytes that SQLite may read behind the end of an integer or a record */
#define PADDING 16

static FILE *out;           /* Where the answers go */

typedef struct Bytes { u8 *at; int size; } Bytes;

static char *input;         /* All of it, with a zero behind it */
static char *next_line;

static void read_input(void){
  size_t size = 0, room = 1<<20, got;
  input = malloc(room+1);
  while( (got = fread(input+size, 1, room-size, stdin))>0 ){
    size += got;
    if( size==room ) input = realloc(input, (room *= 2)+1);
  }
  input[size] = 0;
  next_line = input;
}

/* The next line without its end, or 0. */
static char *line(void){
  char *start = next_line, *end;
  if( *start==0 ) return 0;
  end = strchr(start, '\n');
  if( end==0 ) fail("the last line has no end");
  *end = 0;
  next_line = end+1;
  return start;
}

static int digit(char c){ return c<='9' ? c-'0' : c-'a'+10; }

/* Reads hexadecimal digits up to a space or the end, and moves *text there. */
static Bytes unhex(char **text){
  char *z = *text;
  int n = (int)strcspn(z, " ")/2, i;
  Bytes bytes = { calloc(1, n+PADDING), n };
  for(i=0; i<n; i++) bytes.at[i] = digit(z[2*i])*16 + digit(z[2*i+1]);
  *text = z+2*n;
  return bytes;
}

static void hex(const u8 *z, int n){
  static const char digits[] = "0123456789abcdef";
  int i;
  for(i=0; i<n; i++){ putc_unlocked(digits[z[i]>>4], out); putc_unlocked(digits[z[i]&15], out); }
}

/* ---- Programs for SQLite's virtual machine */

static Parse parse;

static Vdbe *start_program(int registers, int cursors, int parameters){
  Vdbe *v;
  sqlite3ParseObjectInit(&parse, db);
  parse.nMem = registers;
  parse.nTab = cursors;
  parse.nVar = parameters;
  v = sqlite3GetVdbe(&parse);
  if( v==0 ) fail("out of memory");
  return v;
}

static sqlite3_stmt *end_program(Vdbe *v, int results){
  sqlite3VdbeAddOp0(v, OP_Halt);
  sqlite3VdbeSetNumCols(v, results);
  sqlite3VdbeMakeReady(v, &parse);
  parse.pVdbe = 0;
  sqlite3ParseObjectReset(&parse);
  return (sqlite3_stmt*)v;
}

/* What OP_Column gives for a column that the record doesn't have: a text at this address. */
static const char missing[] = "missing";

/* Reads `wanted` columns of the record in parameter 1. */
static sqlite3_stmt *reader(int wanted){
  Vdbe *v = start_program(wanted+1, 1, 1);
  int i;
  sqlite3VdbeAddOp2(v, OP_Variable, 1, 1);
  sqlite3VdbeAddOp3(v, OP_OpenPseudo, 0, 1, wanted);
  for(i=0; i<wanted; i++){
    sqlite3_value *instead = sqlite3ValueNew(db);
    sqlite3ValueSetStr(instead, -1, missing, SQLITE_UTF8, SQLITE_STATIC);
    sqlite3VdbeAddOp3(v, OP_Column, 0, i, i+2);
    sqlite3VdbeAppendP4(v, instead, P4_MEM);
  }
  sqlite3VdbeAddOp2(v, OP_ResultRow, 2, wanted);
  return end_program(v, wanted);
}

/* Writes a record of `columns` parameters. */
static sqlite3_stmt *writer(int columns){
  Vdbe *v = start_program(columns+1, 0, columns);
  int i;
  for(i=1; i<=columns; i++) sqlite3VdbeAddOp2(v, OP_Variable, i, i);
  sqlite3VdbeAddOp3(v, OP_MakeRecord, 1, columns, columns+1);
  sqlite3VdbeAddOp2(v, OP_ResultRow, columns+1, 1);
  return end_program(v, 1);
}

/* A program made by hand gives SQLITE_ERROR for every error, and keeps the real one. */
static int step(sqlite3_stmt *statement){
  int status = sqlite3_step(statement);
  return status==SQLITE_ERROR ? ((Vdbe*)statement)->rc : status;
}

/* Keeps the programs for short rows, since most rows are short. */
static sqlite3_stmt *kept(sqlite3_stmt *(*make)(int), sqlite3_stmt **all, int columns){
  if( columns>=200 ) return make(columns);
  if( all[columns]==0 ) all[columns] = make(columns);
  return all[columns];
}

static void release(sqlite3_stmt *statement, int columns){
  if( columns>=200 ) sqlite3_finalize(statement);
  else sqlite3_reset(statement);
}

/* ---- One line for each line */

static void read_varints(void){
  char *z;
  while( (z = line())!=0 ){
    Bytes bytes = unhex(&z);
    u64 value;
    int used = sqlite3GetVarint(bytes.at, &value);
    if( used>bytes.size ) printf("short\n");
    else printf("%llu %d\n", value, used);
    free(bytes.at);
  }
}

static void write_varints(void){
  char *z;
  while( (z = line())!=0 ){
    u8 bytes[9];
    hex(bytes, sqlite3PutVarint(bytes, strtoull(z, 0, 10)));
    putchar('\n');
  }
}

static void print_column(sqlite3_stmt *statement, int i){
  switch( sqlite3_column_type(statement, i) ){
    case SQLITE_NULL: fprintf(out, "n"); break;
    case SQLITE_INTEGER: fprintf(out, "i%lld", sqlite3_column_int64(statement, i)); break;
    case SQLITE_FLOAT: {
      double number = sqlite3_column_double(statement, i);
      u64 bits;
      memcpy(&bits, &number, 8);
      fprintf(out, "r%016llx", bits);
      break;
    }
    case SQLITE_TEXT:
      fprintf(out, "t");
      hex(sqlite3_column_text(statement, i), sqlite3_column_bytes(statement, i));
      break;
    default:
      fprintf(out, "b");
      hex(sqlite3_column_blob(statement, i), sqlite3_column_bytes(statement, i));
  }
}

/* Reads a record that is followed by bytes of this value, and returns the answer as text. */
static char *read_row(sqlite3_stmt *statement, int wanted, Bytes record, int following){
  char *answer;
  size_t size;
  int i, status;
  memset(record.at+record.size, following, PADDING);
  out = open_memstream(&answer, &size);
  sqlite3_bind_blob(statement, 1, record.at, record.size, SQLITE_STATIC);
  status = step(statement);
  if( status==SQLITE_ROW ){
    for(i=0; i<wanted; i++){
      Mem *column = &((Vdbe*)statement)->pResultRow[i];
      if( (column->flags & MEM_Str) && column->z==missing ) break;
      if( i ) putc(' ', out);
      print_column(statement, i);
    }
  }else if( status==SQLITE_CORRUPT ){
    fprintf(out, "damaged");
  }else{
    fail("reading a row");
  }
  sqlite3_reset(statement);
  fclose(out);
  out = stdout;
  return answer;
}

/* A record may end inside its first integer, the length of its header. SQLite then reads on behind the record, and
** what it answers depends on what lies there. No answer comes from such a record alone, so it counts as damaged. */
static void read_rows(void){
  static sqlite3_stmt *all[200];
  char *z;
  while( (z = line())!=0 ){
    int wanted = (int)strtol(z, &z, 10);
    sqlite3_stmt *statement = kept(reader, all, wanted);
    Bytes record;
    char *one, *other;
    z++;
    record = unhex(&z);
    one = read_row(statement, wanted, record, 0);
    other = read_row(statement, wanted, record, 255);
    puts(strcmp(one, other)==0 ? one : "damaged");
    release(statement, wanted);
    free(one);
    free(other);
    free(record.at);
  }
}

/* The columns of a line, as values. */
typedef struct Cell { char kind; i64 number; Bytes bytes; } Cell;

static int parse_row(char *z, Cell *columns){
  int n = 0;
  while( *z ){
    Cell *column = &columns[n++];
    column->kind = *z++;
    column->bytes.at = 0;
    if( column->kind=='i' ) column->number = strtoll(z, &z, 10);
    if( column->kind=='r' ) column->number = (i64)strtoull(z, &z, 16);
    if( column->kind=='t' || column->kind=='b' ) column->bytes = unhex(&z);
    if( *z==' ' ) z++;
  }
  return n;
}

static void bind_cell(sqlite3_stmt *statement, int i, Cell *column){
  double number;
  switch( column->kind ){
    case 'n': sqlite3_bind_null(statement, i); break;
    case 'i': sqlite3_bind_int64(statement, i, column->number); break;
    case 'r':
      memcpy(&number, &column->number, 8);
      sqlite3_bind_double(statement, i, number);
      break;
    case 't':
      sqlite3_bind_text(statement, i, (char*)column->bytes.at, column->bytes.size, SQLITE_STATIC);
      break;
    default:
      sqlite3_bind_blob(statement, i, column->bytes.at, column->bytes.size, SQLITE_STATIC);
  }
}

#define MOST_COLUMNS 32767

static void write_rows(void){
  static sqlite3_stmt *all[200];
  static Cell columns[MOST_COLUMNS];
  char *z;
  while( (z = line())!=0 ){
    int n = parse_row(z, columns), i;
    sqlite3_stmt *statement = kept(writer, all, n);
    for(i=0; i<n; i++) bind_cell(statement, i+1, &columns[i]);
    if( step(statement)!=SQLITE_ROW ) fail("writing a row");
    hex(sqlite3_column_blob(statement, 0), sqlite3_column_bytes(statement, 0));
    putchar('\n');
    release(statement, n);
    for(i=0; i<n; i++) free(columns[i].bytes.at);
  }
}

/* Whether SQLite writes a row of one blob with this many bytes. */
static void longest(int size){
  sqlite3_stmt *statement = writer(1);
  u8 *blob = calloc(1, (size_t)size+1);
  int status;
  sqlite3_bind_blob(statement, 1, blob, size, SQLITE_STATIC);
  status = step(statement);
  if( status==SQLITE_ROW ) printf("%d bytes\n", sqlite3_column_bytes(statement, 0));
  else if( status==SQLITE_TOOBIG ) printf("too long\n");
  else fail("writing a long row");
}

/* ---- The same work many times, for bench/phase1.py */

typedef struct Records { Bytes *all; int count; int wanted; } Records;

/* Copies the lines' bytes to one place, one behind the other. */
static Records gather(int has_wanted){
  Records records = { 0, 0, 0 };
  int room = 0, total = 0, i;
  u8 *together;
  char *z;
  while( (z = line())!=0 ){
    if( has_wanted ){
      records.wanted = (int)strtol(z, &z, 10);
      z++;
    }
    if( records.count==room ) records.all = realloc(records.all, (room = room*2+1000)*sizeof(Bytes));
    records.all[records.count] = unhex(&z);
    total += records.all[records.count++].size;
  }
  together = calloc(1, total+PADDING);
  for(i=0; i<records.count; i++){
    memcpy(together, records.all[i].at, records.all[i].size);
    free(records.all[i].at);
    records.all[i].at = together;
    together += records.all[i].size;
  }
  return records;
}

static void time_read_varints(int times){
  Records records = gather(0);
  u64 sum = 0;
  int round, i;
  for(round=0; round<times; round++){
    for(i=0; i<records.count; i++){
      u64 value;
      sum += sqlite3GetVarint(records.all[i].at, &value);
      sum += value;
    }
  }
  printf("%llu\n", sum);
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
    for(i=0; i<count; i++) size += sqlite3PutVarint(bytes+size, values[i]);
    sum += size + bytes[size/2];
  }
  printf("%llu\n", sum);
}

/* Adds up what the columns hold, so that no compiler can leave out the work. */
static u64 add_columns(u64 sum, Mem *columns, int n){
  int i;
  for(i=0; i<n; i++){
    Mem *column = &columns[i];
    if( column->flags & (MEM_Int|MEM_Real) ) sum += (u64)column->u.i;
    else if( column->flags & (MEM_Str|MEM_Blob) ) sum += column->n;
    else sum += 1;
  }
  return sum;
}

/* Reads each row with the function that index lookups use. It lends text instead of copying it. */
static void time_unpack_rows(int times){
  Records records = gather(1);
  KeyInfo *info = sqlite3KeyInfoAlloc(db, records.wanted, 0);
  UnpackedRecord *row = sqlite3VdbeAllocUnpackedRecord(info);
  u64 sum = 0;
  int round, i;
  for(round=0; round<times; round++){
    for(i=0; i<records.count; i++){
      row->nField = records.wanted;
      sqlite3VdbeRecordUnpack(records.all[i].size, records.all[i].at, row);
      sum = add_columns(sum, row->aMem, row->nField);
    }
  }
  printf("%llu\n", sum);
}

/* Reads each row with OP_Column, as a SELECT does. It copies text. */
static void time_read_rows(int times){
  Records records = gather(1);
  int rows = records.count, wanted = records.wanted, again, i, column;
  int record = rows+1, counter = rows+2, first = rows+3;
  Vdbe *v = start_program(rows+2+wanted, 1, rows);
  sqlite3_stmt *statement;
  for(i=1; i<=rows; i++) sqlite3VdbeAddOp2(v, OP_Variable, i, i);
  sqlite3VdbeAddOp2(v, OP_Integer, times, counter);
  sqlite3VdbeAddOp3(v, OP_OpenPseudo, 0, record, wanted);
  again = sqlite3VdbeCurrentAddr(v);
  for(i=1; i<=rows; i++){
    sqlite3VdbeAddOp2(v, OP_SCopy, i, record);
    sqlite3VdbeAddOp1(v, OP_NullRow, 0);     /* A new row: forget what is known of the last one */
    for(column=0; column<wanted; column++) sqlite3VdbeAddOp3(v, OP_Column, 0, column, first+column);
  }
  sqlite3VdbeAddOp2(v, OP_DecrJumpZero, counter, sqlite3VdbeCurrentAddr(v)+2);
  sqlite3VdbeAddOp2(v, OP_Goto, 0, again);
  sqlite3VdbeAddOp2(v, OP_ResultRow, first, wanted);
  statement = end_program(v, wanted);
  for(i=0; i<rows; i++) sqlite3_bind_blob(statement, i+1, records.all[i].at, records.all[i].size, SQLITE_STATIC);
  if( step(statement)!=SQLITE_ROW ) fail("reading rows");
  printf("%llu\n", add_columns(0, ((Vdbe*)statement)->pResultRow, wanted));
}

static void time_write_rows(int times){
  static Cell columns[MOST_COLUMNS];
  static int starts[MOST_COLUMNS];
  int rows = 0, n = 0, again, i;
  char *z;
  Vdbe *v;
  sqlite3_stmt *statement;
  while( (z = line())!=0 ){
    starts[rows++] = n;
    n += parse_row(z, columns+n);
  }
  starts[rows] = n;
  v = start_program(n+2, 0, n);
  for(i=1; i<=n; i++) sqlite3VdbeAddOp2(v, OP_Variable, i, i);
  sqlite3VdbeAddOp2(v, OP_Integer, times, n+2);
  again = sqlite3VdbeCurrentAddr(v);
  for(i=0; i<rows; i++) sqlite3VdbeAddOp3(v, OP_MakeRecord, starts[i]+1, starts[i+1]-starts[i], n+1);
  sqlite3VdbeAddOp2(v, OP_DecrJumpZero, n+2, sqlite3VdbeCurrentAddr(v)+2);
  sqlite3VdbeAddOp2(v, OP_Goto, 0, again);
  sqlite3VdbeAddOp2(v, OP_ResultRow, n+1, 1);
  statement = end_program(v, 1);
  for(i=0; i<n; i++) bind_cell(statement, i+1, &columns[i]);
  if( step(statement)!=SQLITE_ROW ) fail("writing rows");
  printf("%d\n", sqlite3_column_bytes(statement, 0));
}

int main(int argc, char **argv){
  const char *command = argc>1 ? argv[1] : "";
  int number = argc>2 ? atoi(argv[2]) : 0;
  out = stdout;
  if( sqlite3_open(":memory:", &db) ) fail("opening a database");
  if( strcmp(command, "longest")==0 ){ longest(number); return 0; }
  read_input();
  if( strcmp(command, "read-varints")==0 ) read_varints();
  else if( strcmp(command, "write-varints")==0 ) write_varints();
  else if( strcmp(command, "read-rows")==0 ) read_rows();
  else if( strcmp(command, "write-rows")==0 ) write_rows();
  else if( strcmp(command, "time-read-varints")==0 ) time_read_varints(number);
  else if( strcmp(command, "time-write-varints")==0 ) time_write_varints(number);
  else if( strcmp(command, "time-unpack-rows")==0 ) time_unpack_rows(number);
  else if( strcmp(command, "time-read-rows")==0 ) time_read_rows(number);
  else if( strcmp(command, "time-write-rows")==0 ) time_write_rows(number);
  else fail("no such command");
  return 0;
}
