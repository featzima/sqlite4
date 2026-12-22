/* The commands of tables (src/main.rt, beside this file), done by SQLite's own code.
**
** It takes each page for the root of a table, which SQL can't do. So this includes SQLite's source, and calls the
** functions of its B-trees that a SELECT calls.
*/
#include "sqlite3.c"
#include <stdio.h>

static void fail(const char *what){
  fprintf(stderr, "sqlite tables: %s\n", what);
  exit(1);
}

#include "../codec/programs.h"
#include "values.h"

/* ---- Pages in memory. A page may end in the middle of a number that SQLite reads, and SQLite then takes the rest from
** whatever comes behind the page. Here that is always 255, so that the number is one that no file has. */

#define BEHIND 8

typedef struct Cache { int page, extra; unsigned slots, used; struct Entry **table; } Cache;
typedef struct Entry { sqlite3_pcache_page base; unsigned key; struct Entry *next; } Entry;

static int cache_init(void *unused){ return SQLITE_OK; }
static sqlite3_pcache *cache_create(int page, int extra, int purgeable){
  Cache *cache = calloc(1, sizeof *cache);
  cache->page = page;
  cache->extra = extra;
  cache->slots = 1024;
  cache->table = calloc(cache->slots, sizeof *cache->table);
  return (sqlite3_pcache*)cache;
}
static void cache_size(sqlite3_pcache *it, int size){}
static int cache_count(sqlite3_pcache *it){ return ((Cache*)it)->used; }
static sqlite3_pcache_page *cache_fetch(sqlite3_pcache *it, unsigned key, int create){
  Cache *cache = (Cache*)it;
  Entry *entry, **first = &cache->table[key%cache->slots];
  for(entry=*first; entry; entry=entry->next) if( entry->key==key ) return &entry->base;
  if( create==0 ) return 0;
  entry = calloc(1, sizeof *entry);
  entry->base.pBuf = malloc(cache->page+BEHIND);
  memset((u8*)entry->base.pBuf+cache->page, 255, BEHIND);
  entry->base.pExtra = calloc(1, cache->extra);
  entry->key = key;
  entry->next = *first;
  *first = entry;
  cache->used++;
  return &entry->base;
}
static void cache_drop(Cache *cache, Entry *gone){
  Entry **at = &cache->table[gone->key%cache->slots];
  while( *at!=gone ) at = &(*at)->next;
  *at = gone->next;
  free(gone->base.pBuf);
  free(gone->base.pExtra);
  free(gone);
  cache->used--;
}
static void cache_unpin(sqlite3_pcache *it, sqlite3_pcache_page *page, int discard){
  if( discard || ((Cache*)it)->used>2000 ) cache_drop((Cache*)it, (Entry*)page);
}
static void cache_rekey(sqlite3_pcache *it, sqlite3_pcache_page *page, unsigned from, unsigned to){ fail("a page moves"); }
static void cache_truncate(sqlite3_pcache *it, unsigned limit){
  Cache *cache = (Cache*)it;
  unsigned i;
  for(i=0; i<cache->slots; i++){
    Entry *entry = cache->table[i], *next;
    for(; entry; entry=next){
      next = entry->next;
      if( entry->key>=limit ) cache_drop(cache, entry);
    }
  }
}
static void cache_destroy(sqlite3_pcache *it){
  cache_truncate(it, 0);
  free(((Cache*)it)->table);
  free(it);
}
static sqlite3_pcache_methods2 cache = { 1, 0, cache_init, 0, cache_create, cache_size, cache_count, cache_fetch,
  cache_unpin, cache_rekey, cache_truncate, cache_destroy, 0 };

/* ---- What tables prints */

/* SQLite calls it an I/O error if the file ends within a long record. For ours that is damage like any other, and so is a
** record over SQLite's limit. */
static const char *ending(int rc){
  if( rc==SQLITE_IOERR_SHORT_READ ) return "damaged";
  switch( rc&255 ){
    case SQLITE_EMPTY: case SQLITE_DONE: return "end";
    case SQLITE_CORRUPT: case SQLITE_TOOBIG: return "damaged";
    default: return sqlite3ErrStr(rc);
  }
}

/* Loads the whole record at which the cursor stands. */
static u8 *record;
static i64 record_size;
static int load(BtCursor *cursor){
  static i64 room;
  record_size = sqlite3BtreePayloadSize(cursor);
  if( record_size>sqlite3BtreeMaxRecordSize(cursor) ) return SQLITE_CORRUPT;
  if( record_size>room ) record = realloc(record, room = 2*record_size);
  return sqlite3BtreePayload(cursor, 0, (u32)record_size, record);
}

/* Goes through the table with this root. Prints each row, or gives their number and a sum over them. */
static const char *scan(Btree *tree, Pgno root, int print, u64 *count, u64 *sum){
  BtCursor *cursor = calloc(1, sqlite3BtreeCursorSize());
  int rc, empty = 0;
  *count = 0;
  *sum = FIRST_SUM;
  rc = sqlite3BtreeCursor(tree, root, 0, 0, cursor);
  if( rc==SQLITE_OK ){
    rc = sqlite3BtreeFirst(cursor, &empty);
    if( rc==SQLITE_OK && empty ) rc = SQLITE_DONE;
    while( rc==SQLITE_OK ){
      i64 rowid = sqlite3BtreeIntegerKey(cursor);
      rc = load(cursor);
      if( rc!=SQLITE_OK ) break;
      if( print ){
        fprintf(out, "%lld ", rowid);
        hex(record, record_size);
        putc('\n', out);
      }
      ++*count;
      *sum = mix(mix(mix(*sum, &rowid, 8), &record_size, 8), record, record_size);
      rc = sqlite3BtreeNext(cursor, 0);
    }
    sqlite3BtreeCloseCursor(cursor);
  }
  free(cursor);
  return ending(rc);
}

/* Goes through the table with this root by the instructions that a SELECT runs. It makes a row of the rowid and the first
** columns. `missing` is a default for each of these, or 0. */
static sqlite3_stmt *reader(sqlite3 *db, Pgno root, int columns, const char *missing){
  Vdbe *v = start_program(db, columns+1, 1, 0);
  int i, first;
  sqlite3VdbeUsesBtree(v, 0);
  sqlite3VdbeAddOp3(v, OP_Transaction, 0, 0, 0);
  sqlite3VdbeAddOp4Int(v, OP_OpenRead, 0, (int)root, 0, columns);
  first = sqlite3VdbeAddOp1(v, OP_Rewind, 0);
  sqlite3VdbeAddOp2(v, OP_Rowid, 0, 1);
  for(i=0; i<columns; i++){
    sqlite3VdbeAddOp3(v, OP_Column, 0, i, i+2);
    if( missing ){
      sqlite3_value *value = sqlite3ValueNew(db);
      sqlite3ValueSetStr(value, -1, missing, SQLITE_UTF8, SQLITE_STATIC);
      sqlite3VdbeAppendP4(v, value, P4_MEM);
    }
  }
  sqlite3VdbeAddOp2(v, OP_ResultRow, 1, columns+1);
  sqlite3VdbeAddOp2(v, OP_Next, 0, first+1);
  sqlite3VdbeJumpHere(v, first);
  return end_program(v, columns+1);
}

/* Damage that ours notices, but a SELECT only if it needs that part of the record: pages of it that are missing, and a
** wrong first integer, which is the length of the header. If the record ends inside of that, a SELECT reads on behind the
** record, and what it answers depends on what lies there. */
static int check_whole_record(BtCursor *cursor){
  u32 header;
  int i, rc = load(cursor);
  if( rc!=SQLITE_OK ) return rc;
  for(i=0; i<record_size && i<8 && record[i]>=128; i++){}
  if( i==record_size ) return SQLITE_CORRUPT;
  i = getVarint32(record, header);
  return header!=0 && (header>record_size || header<=(u32)i) ? SQLITE_CORRUPT : SQLITE_OK;
}

/* The rows as a SELECT gives them. A text stays as it is, whatever encoding the database has. */
static void select_all(sqlite3 *db, Pgno root, int columns, int show){
  static const char missing[] = "missing";
  sqlite3_stmt *statement = reader(db, root, columns, missing);
  Answer answer;
  int rc, i, stored;
  begin_answer(&answer, root, show);
  while( (rc = step(statement))==SQLITE_ROW ){
    Mem *row = ((Vdbe*)statement)->pResultRow;
    rc = check_whole_record(((Vdbe*)statement)->apCsr[0]->uc.pCursor);
    if( rc!=SQLITE_OK ) break;
    add_rowid(&answer, row[0].u.i);
    for(i=1, stored=0; i<=columns; i++){
      Mem *it = &row[i];
      i64 bits;
      if( (it->flags & MEM_Str) && it->z==missing ){ add_value(&answer, 'n', 0, 0, 0); continue; }
      stored++;
      if( it->flags & MEM_Int ) add_value(&answer, 'i', it->u.i, 0, 0);
      else if( it->flags & MEM_Real ){ memcpy(&bits, &it->u.r, 8); add_value(&answer, 'r', bits, 0, 0); }
      else if( it->flags & MEM_Str ) add_value(&answer, 't', 0, (u8*)it->z, it->n);
      else if( it->flags & MEM_Blob ) add_value(&answer, 'b', 0, (u8*)it->z, it->n);
      else add_value(&answer, 'n', 0, 0, 0);
    }
    end_row(&answer, stored);
  }
  end_answer(&answer, root, ending(rc));
  sqlite3_finalize(statement);
}

/* The 16 numbers from byte 36 of the header on. The last is no setting of a Btree, but its page has it. */
static void numbers(const char *name, Btree *tree){
  int i;
  fprintf(out, "%s:", name);
  for(i=0; i<15; i++){
    u32 number;
    sqlite3BtreeGetMeta(tree, i, &number);
    fprintf(out, " %u", number);
  }
  fprintf(out, " %u\n", sqlite3Get4byte(tree->pBt->pPage1->aData+96));
}

/* With `columns` it prints values, and otherwise whole records. */
static void tables(const char *path, int print, int columns){
  const char *file = columns>=0 && strrchr(path, '/') ? strrchr(path, '/')+1 : path;
  sqlite3 *db;
  Btree *tree;
  int rc;
  char *uri = sqlite3_mprintf("file:%s?immutable=1", path);
  if( sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY|SQLITE_OPEN_URI, 0)!=SQLITE_OK ){
    fprintf(out, "%s: can't open\n", file);
  }else{
    sqlite3_mutex_enter(db->mutex);
    tree = db->aDb[0].pBt;
    sqlite3BtreeEnter(tree);
    rc = sqlite3BtreeBeginTrans(tree, 0, 0);
    if( rc!=SQLITE_OK ){
      fprintf(out, "%s: %s\n", file, rc==SQLITE_NOTADB ? "not a database" : ending(rc));
    }else if( columns>=0 ){
      Pgno root, last = last_root(path);
      numbers(file, tree);
      sqlite3BtreeCommit(tree);
      for(root=0; root<=last; root++) select_all(db, root, columns, print);
    }else{
      BtShared *shared = tree->pBt;
      Pgno root;
      fprintf(out, "%s: %u pages of %u bytes, %u usable\n", file, shared->nPage, shared->pageSize, shared->usableSize);
      for(root=0; root<=shared->nPage+1; root++){
        u64 count, sum;
        const char *end;
        if( print ) fprintf(out, "root %u\n", root);
        end = scan(tree, root, print, &count, &sum);
        if( print ) fprintf(out, "%s\n", end);
        else fprintf(out, "%u %llu %016llx %s\n", root, count, sum, end);
      }
      sqlite3BtreeCommit(tree);
    }
    sqlite3BtreeLeave(tree);
    sqlite3_mutex_leave(db->mutex);
  }
  sqlite3_close(db);
  sqlite3_free(uri);
}

/* Opens a file and reads one of its tables, many times. */
static void take_time(const char *file, Pgno root, int times){
  u64 count = 0, sum = 0;
  u8 *record = 0;
  i64 room = 0;
  while( times-- ){
    sqlite3 *db;
    Btree *tree;
    BtCursor *cursor = calloc(1, sqlite3BtreeCursorSize());
    int rc, empty;
    if( sqlite3_open_v2(file, &db, SQLITE_OPEN_READONLY, 0)!=SQLITE_OK ) fail("can't open");
    tree = db->aDb[0].pBt;
    if( sqlite3BtreeBeginTrans(tree, 0, 0)!=SQLITE_OK || sqlite3BtreeCursor(tree, root, 0, 0, cursor)!=SQLITE_OK ) fail("can't begin");
    rc = sqlite3BtreeFirst(cursor, &empty);
    while( rc==SQLITE_OK && !empty ){
      i64 rowid = sqlite3BtreeIntegerKey(cursor), size = sqlite3BtreePayloadSize(cursor);
      if( size>room ) record = realloc(record, room = 2*size);
      if( sqlite3BtreePayload(cursor, 0, (u32)size, record)!=SQLITE_OK ) fail("damaged");
      count++;
      sum += rowid+size+record[size-1];
      rc = sqlite3BtreeNext(cursor, 0);
    }
    sqlite3BtreeCloseCursor(cursor);
    free(cursor);
    sqlite3BtreeCommit(tree);
    sqlite3_close(db);
  }
  fprintf(out, "%llu %llu\n", count, sum);
}

/* The same with the functions that an app calls. */
static void time_values(const char *file, Pgno root, int times, int columns){
  u64 count = 0, sum = 0;
  int i;
  while( times-- ){
    sqlite3 *db;
    sqlite3_stmt *statement;
    if( sqlite3_open_v2(file, &db, SQLITE_OPEN_READONLY, 0)!=SQLITE_OK ) fail("can't open");
    statement = reader(db, root, columns, 0);
    while( sqlite3_step(statement)==SQLITE_ROW ){
      count++;
      sum += sqlite3_column_int64(statement, 0);
      for(i=1; i<=columns; i++){
        double number;
        u64 bits;
        switch( sqlite3_column_type(statement, i) ){
          case SQLITE_INTEGER: sum += sqlite3_column_int64(statement, i); break;
          case SQLITE_FLOAT:
            number = sqlite3_column_double(statement, i);
            memcpy(&bits, &number, 8);
            sum += bits;
            break;
          case SQLITE_NULL: sum += 1; break;
          default: {
            const u8 *bytes = sqlite3_column_blob(statement, i);
            int size = sqlite3_column_bytes(statement, i);
            sum += size + (size ? bytes[size-1] : 0);
          }
        }
      }
    }
    sqlite3_finalize(statement);
    sqlite3_close(db);
  }
  fprintf(out, "%llu %llu\n", count, sum);
}

int main(int argc, char **argv){
  const char *command = argc>1 ? argv[1] : "";
  int i, columns = -1, first = 2;
  out = stdout;
  if( strcmp(command, "time")==0 && argc==5 ){ take_time(argv[2], atoi(argv[3]), atoi(argv[4])); return 0; }
  if( strcmp(command, "time-values")==0 && argc==6 ){
    time_values(argv[2], atoi(argv[3]), atoi(argv[4]), atoi(argv[5]));
    return 0;
  }
  /* How much ours reads at once makes no difference here. */
  if( argc>4 && (strcmp(command, "values")==0 || strcmp(command, "show")==0) ){ columns = atoi(argv[2]); first = 4; }
  else if( strcmp(command, "roots")!=0 && strcmp(command, "rows")!=0 ){
    fail("usage: roots|rows FILE..., values|show COLUMNS ENOUGH FILE..., time FILE ROOT TIMES, or time-values FILE ROOT TIMES COLUMNS");
  }
  sqlite3_config(SQLITE_CONFIG_PCACHE2, &cache);
  for(i=first; i<argc; i++) tables(argv[i], strcmp(command, "rows")==0 || strcmp(command, "show")==0, columns);
  return 0;
}
