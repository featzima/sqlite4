/* How the command `columns` prints what a CREATE TABLE says, and a CREATE INDEX. sqlite.c, beside this file, and tests/calls/tables.c include
** it, so that their answers can only differ in what they read. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void print_hex(const uint8_t *z, size_t n){
  size_t i;
  for(i=0; i<n; i++) printf("%02x", z[i]);
}

/* A number as it was written. SQLite forgets that for integers below 2^31, so all integers get the same form here. */
static void print_number(const uint8_t *z, size_t n){
  char text[24];
  int hex;
  if( n>0 && z[0]=='-' ){ putchar('-'); z++; n--; }
  hex = n>2 && z[0]=='0' && (z[1]|32)=='x';
  while( n>1 && z[0]=='0' && z[1]>='0' && z[1]<='9' ){ z++; n--; }
  if( n>0 && n<sizeof text ){
    char *end;
    unsigned long long value;
    memcpy(text, z, n);
    text[n] = 0;
    if( strspn(text, hex ? "0123456789abcdefABCDEFxX" : "0123456789")==n && (hex ? n<=18 : n<=19) ){
      value = strtoull(text, &end, hex ? 16 : 10);
      if( *end==0 ){ printf(value>0x7fffffff && hex ? "0x%llx" : "%llu", value); return; }
    }
  }
  fwrite(z, 1, n, stdout);
}

static void print_column(const uint8_t *name, size_t name_size, const uint8_t *type, size_t type_size, int affinity, int marks,
                         int kind, const uint8_t *text, size_t text_size){
  putchar(' ');
  print_hex(name, name_size);
  putchar(':');
  print_hex(type, type_size);
  printf(":%c%d", affinity, marks);
  if( kind==0 ) return;
  putchar("0ntb?"[kind]);
  if( kind==1 ) print_number(text, text_size); else print_hex(text, text_size);
}

/* What an index sorts by. */
static void begin_index(int is_primary){ printf(is_primary ? " [p" : " ["); }
static void print_sorted(int column, int collation, int is_descending){
  printf(" %d%s%s", column, (const char*[]){ "", "nc", "rt", "?" }[collation], is_descending ? "-" : "");
}
static void end_index(void){ putchar(']'); }
