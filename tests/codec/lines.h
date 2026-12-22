/* The lines of text that sqlite.c and tests/calls/codec.c read and write. cases.py makes them.
**
** The program that includes this has the types u8, u64 and i64, and `fail`, which reports a problem and ends it.
*/
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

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

#define MOST_COLUMNS 32767

/* ---- Many lines, for work that is done many times */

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
