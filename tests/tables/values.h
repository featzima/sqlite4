/* How the commands `values`, `show` and `lookups` print the rows of a table, and what `lookups` looks up. sqlite.c, beside
** this file, and tests/calls/tables.c include it, so that their answers can only differ in what they read. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static FILE *out;                   /* Where the answers go */

static void hex(const uint8_t *z, int64_t n){
  static const char digits[] = "0123456789abcdef";
  int64_t i;
  for(i=0; i<n; i++){ putc_unlocked(digits[z[i]>>4], out); putc_unlocked(digits[z[i]&15], out); }
}

/* FNV-1a */
#define FIRST_SUM 0xcbf29ce484222325
static uint64_t mix(uint64_t sum, const void *bytes, int64_t n){
  const uint8_t *z = bytes;
  int64_t i;
  for(i=0; i<n; i++) sum = (sum^z[i])*0x100000001b3;
  return sum;
}

/* `show` prints each row. `values` only counts them, and adds up what they hold. */
typedef struct Answer { int show; long long rows; uint64_t sum; } Answer;

static void begin_answer(Answer *answer, unsigned root, int show){
  Answer empty = { show, 0, FIRST_SUM };
  *answer = empty;
  if( show ) fprintf(out, "root %u\n", root);
}

static void add_rowid(Answer *answer, int64_t rowid){
  answer->rows++;
  if( answer->show ) fprintf(out, "%lld", (long long)rowid);
  else answer->sum = mix(answer->sum, &rowid, 8);
}

/* A value is 'i' or 'r' with a number, which is a real's bits, or 't' or 'b' with bytes, or 'n'. */
static void add_value(Answer *answer, char kind, int64_t number, const uint8_t *bytes, int64_t size){
  if( answer->show ){
    fprintf(out, " %c", kind);
    if( kind=='i' ) fprintf(out, "%lld", (long long)number);
    if( kind=='r' ) fprintf(out, "%016llx", (unsigned long long)number);
    hex(bytes, size);
  }else{
    answer->sum = mix(mix(mix(answer->sum, &kind, 1), &number, 8), &size, 8);
    answer->sum = mix(answer->sum, bytes, size);
  }
}

/* Of all columns, the file has this many. */
static void end_row(Answer *answer, int64_t stored){
  if( answer->show ) fprintf(out, " /%lld\n", (long long)stored);
  else answer->sum = mix(answer->sum, &stored, 8);
}

static void end_answer(Answer *answer, unsigned root, const char *how){
  if( answer->show ) fprintf(out, "%s\n", how);
  else fprintf(out, "%u %lld %016llx %s\n", root, answer->rows, (unsigned long long)answer->sum, how);
}

/* Both take each page that the file has room for as a root, and one more. */
static unsigned last_root(const char *path){
  uint8_t start[18] = {0};
  FILE *file = fopen(path, "rb");
  long size = 0;
  unsigned page;
  if( file ){
    if( fread(start, 1, 18, file)==18 && fseek(file, 0, SEEK_END)==0 ) size = ftell(file);
    fclose(file);
  }
  page = (unsigned)start[16]<<8 | (unsigned)start[17]<<16;
  return page ? (unsigned)(size/page)+1 : 1;
}

/* ---- Lookups. `keys` of sqlite.c makes files of them. Numbers are in the order of bytes that all our processors have. */

typedef struct Lookup {
  int by_rowid;                     /* or else by an index */
  uint32_t table, index;            /* Their roots. If the table is 0, the index's own entries are what is looked for. */
  int64_t rowid;
  const uint8_t *orders, *key;      /* How the index sorts, and a record */
  uint32_t orders_size, key_size;
} Lookup;

static uint8_t *load_file(const char *path, size_t *size){
  FILE *file = fopen(path, "rb");
  uint8_t *all;
  if( file==0 || fseek(file, 0, SEEK_END)!=0 ) fail("can't read a file");
  *size = (size_t)ftell(file);
  rewind(file);
  all = malloc(*size+1);
  if( fread(all, 1, *size, file)!=*size ) fail("can't read a file");
  fclose(file);
  return all;
}

/* Gives the place of the next one. */
static const uint8_t *next_lookup(const uint8_t *z, Lookup *it){
  memset(it, 0, sizeof *it);
  it->by_rowid = z[0]=='r';
  memcpy(&it->table, z+1, 4);
  if( it->by_rowid ){
    memcpy(&it->rowid, z+5, 8);
    return z+13;
  }
  memcpy(&it->index, z+5, 4);
  it->orders_size = z[9];
  it->orders = z+10;
  memcpy(&it->key_size, it->orders+it->orders_size, 4);
  it->key = it->orders+it->orders_size+4;
  return it->key+it->key_size;
}

/* A value of a key. The kinds are SQLite's: 1 an integer, 2 a real, 3 a text, 4 a blob, 5 NULL. */
typedef struct Part { int kind; int64_t number; double real; const uint8_t *bytes; int size; } Part;

/* Takes a key apart, which isn't damaged. Gives how many values it has. */
static int parts_of(const uint8_t *key, Part parts[]){
  int count = 0, header = key[0], place = 1, body, i;
  if( header>=128 ){ header = (header&127)<<7 | key[1]; place = 2; }
  for(body=header; place<header; count++){
    static const int widths[] = { 0, 1, 2, 3, 4, 6, 8, 8, 0, 0 };
    Part *it = &parts[count];
    uint32_t type = key[place++];
    if( type>=128 ){
      type = (type&127)<<7 | (key[place]&127);
      if( key[place++]>=128 ){ type = type<<7 | (key[place]&127); place++; }
    }
    memset(it, 0, sizeof *it);
    if( type==0 ) it->kind = 5;
    else if( type>=12 ){
      it->kind = type&1 ? 3 : 4;
      it->size = (int)(type-12)/2;
      it->bytes = key+body;
      body += it->size;
    }else{
      uint64_t bits = 0;
      if( type==8 || type==9 ) bits = type-8;
      else{
        if( type!=7 && key[body]>=128 ) bits = ~(uint64_t)0;
        for(i=0; i<widths[type]; i++) bits = bits<<8 | key[body++];
      }
      it->kind = type==7 ? 2 : 1;
      it->number = (int64_t)bits;
      memcpy(&it->real, &bits, 8);
    }
  }
  return count;
}

/* The answers to `together` lookups become one line, unless each is shown. It says how the last one ended. */
static void begin_lookup(Answer *answer, long number, long together, int show){
  if( show ) fprintf(out, "lookup %ld\n", number);
  if( show || number%together==0 ){ answer->show = show; answer->rows = 0; answer->sum = FIRST_SUM; }
}
/* `found` is whether a table has the rowid itself, and not only larger ones. Damage hides that. An index without order has
** no right answer. */
static void end_lookup(Answer *answer, long number, long last, long together, char found, const char *how, int has_order){
  if( strcmp(how, "damaged")==0 ) found = 0;
  if( answer->show ) fprintf(out, "%s%s\n", found ? "found, " : "", how);
  else{
    answer->sum = mix(mix(answer->sum, &found, 1), how, (int64_t)strlen(how));
    if( number%together==together-1 || number==last ){
      fprintf(out, "%ld %lld %016llx %s%s\n", number, answer->rows, (unsigned long long)answer->sum, how,
              has_order || together>1 ? "" : " without order");
    }
  }
}
static long count_lookups(const uint8_t *all, size_t size){
  const uint8_t *z = all;
  Lookup it;
  long count = 0;
  while( z<all+size ){ z = next_lookup(z, &it); count++; }
  if( z!=all+size ) fail("the lookups are cut off");
  return count;
}
