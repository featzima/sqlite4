/* How the commands `values` and `show` print the rows of a table. sqlite.c, beside this file, and tests/calls/tables.c
** include it, so that their answers can only differ in what they read. */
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
