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

/* Goes through the table or index with this root. Prints each row, or gives their number and a sum over them. An entry of
** an index has the rowid 0. */
static const char *scan(Btree *tree, Pgno root, KeyInfo *index, int print, u64 *count, u64 *sum){
  BtCursor *cursor = calloc(1, sqlite3BtreeCursorSize());
  int rc, empty = 0;
  *count = 0;
  *sum = FIRST_SUM;
  rc = sqlite3BtreeCursor(tree, root, 0, index, cursor);
  if( rc==SQLITE_OK ){
    rc = sqlite3BtreeFirst(cursor, &empty);
    if( rc==SQLITE_OK && empty ) rc = SQLITE_DONE;
    while( rc==SQLITE_OK ){
      i64 rowid = index ? 0 : sqlite3BtreeIntegerKey(cursor);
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

/* Goes through the table with this root by the instructions that a SELECT runs, or through a table WITHOUT ROWID or an index.
** It makes a row of the rowid and the first columns. `missing` is a default for each of these, or 0. */
static sqlite3_stmt *reader(sqlite3 *db, Pgno root, int is_index, int columns, const char *missing){
  Vdbe *v = start_program(db, columns+1, 1, 0);
  int i, first;
  sqlite3VdbeUsesBtree(v, 0);
  sqlite3VdbeAddOp3(v, OP_Transaction, 0, 0, 0);
  if( is_index ) sqlite3VdbeAddOp4(v, OP_OpenRead, 0, (int)root, 0, (char*)sqlite3KeyInfoAlloc(db, columns+1, 0), P4_KEYINFO);
  else sqlite3VdbeAddOp4Int(v, OP_OpenRead, 0, (int)root, 0, columns);
  first = sqlite3VdbeAddOp1(v, OP_Rewind, 0);
  if( is_index ) sqlite3VdbeAddOp2(v, OP_Integer, 0, 1);
  else sqlite3VdbeAddOp2(v, OP_Rowid, 0, 1);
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

/* A text stays as it is, whatever encoding the database has. Gives whether the record has the value. */
static int add_mem(Answer *answer, const Mem *it, const char *missing){
  i64 bits;
  if( (it->flags & MEM_Str) && it->z==missing ){ add_value(answer, 'n', 0, 0, 0); return 0; }
  if( it->flags & MEM_Int ) add_value(answer, 'i', it->u.i, 0, 0);
  else if( it->flags & MEM_Real ){ memcpy(&bits, &it->u.r, 8); add_value(answer, 'r', bits, 0, 0); }
  else if( it->flags & MEM_Str ) add_value(answer, 't', 0, (u8*)it->z, it->n);
  else if( it->flags & MEM_Blob ) add_value(answer, 'b', 0, (u8*)it->z, it->n);
  else add_value(answer, 'n', 0, 0, 0);
  return 1;
}

/* The rows as a SELECT gives them. */
static void select_all(sqlite3 *db, Pgno root, int is_index, int columns, int show){
  static const char missing[] = "missing";
  sqlite3_stmt *statement = reader(db, root, is_index, columns, missing);
  Answer answer;
  int rc, i, stored;
  begin_answer(&answer, root, show);
  while( (rc = step(statement))==SQLITE_ROW ){
    Mem *row = ((Vdbe*)statement)->pResultRow;
    rc = check_whole_record(((Vdbe*)statement)->apCsr[0]->uc.pCursor);
    if( rc!=SQLITE_OK ) break;
    add_rowid(&answer, row[0].u.i);
    for(i=1, stored=0; i<=columns; i++) stored += add_mem(&answer, &row[i], missing);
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
      for(root=0; root<=last; root++){
        select_all(db, root, 0, columns, print);
        select_all(db, root, 1, columns, print);
      }
    }else{
      BtShared *shared = tree->pBt;
      KeyInfo *index = sqlite3KeyInfoAlloc(db, 1, 0);
      Pgno root;
      int i;
      fprintf(out, "%s: %u pages of %u bytes, %u usable\n", file, shared->nPage, shared->pageSize, shared->usableSize);
      for(root=0; root<=shared->nPage+1; root++) for(i=0; i<2; i++){
        u64 count, sum;
        const char *end;
        if( print ) fprintf(out, i ? "root %u of an index\n" : "root %u\n", root);
        end = scan(tree, root, i ? index : 0, print, &count, &sum);
        if( print ) fprintf(out, "%s\n", end);
        else fprintf(out, "%u %llu %016llx %s\n", root, count, sum, end);
      }
      sqlite3KeyInfoUnref(index);
      sqlite3BtreeCommit(tree);
    }
    sqlite3BtreeLeave(tree);
    sqlite3_mutex_leave(db->mutex);
  }
  sqlite3_close(db);
  sqlite3_free(uri);
}

/* ---- Lookups, by the instructions that a SELECT with a WHERE runs */

static KeyInfo *key_info(sqlite3 *db, const Lookup *it, int columns){
  static const char *const names[] = { "BINARY", "NOCASE", "RTRIM" };
  int count = it->orders_size, i;
  KeyInfo *info = sqlite3KeyInfoAlloc(db, count ? count : 1, columns+1);
  for(i=0; i<count; i++){
    /* SQLite has no function for the first one, but compares bytes. */
    info->aColl[i] = it->orders[i]>>1 ? sqlite3FindCollSeq(db, ENC(db), names[it->orders[i]>>1], 0) : 0;
    info->aSortFlags[i] = it->orders[i]&1 ? KEYINFO_ORDER_DESC : 0;
  }
  return info;
}

/* Finds the row with a rowid, or the next one if there is none, or the rows that an index leads to by `parts` values. A last
** register says whether the rowid itself is there, by the search that SQLite uses for `rowid = ?`. */
static sqlite3_stmt *finder(sqlite3 *db, const Lookup *it, int parts, int columns, const char *missing){
  int first_key = columns+2, from = it->by_rowid || it->table ? 0 : 1, i, seek, loop = 0, beyond = 0;
  Vdbe *v = start_program(db, first_key+parts+1, 2, parts);
  sqlite3VdbeUsesBtree(v, 0);
  sqlite3VdbeAddOp3(v, OP_Transaction, 0, 0, 0);
  if( from==0 ) sqlite3VdbeAddOp4Int(v, OP_OpenRead, 0, (int)it->table, 0, columns);
  if( !it->by_rowid ) sqlite3VdbeAddOp4(v, OP_OpenRead, 1, (int)it->index, 0, (char*)key_info(db, it, columns), P4_KEYINFO);
  for(i=0; i<parts; i++) sqlite3VdbeAddOp2(v, OP_Variable, i+1, first_key+i);
  sqlite3VdbeAddOp2(v, OP_Integer, 0, first_key+parts);
  if( it->by_rowid ){
    if( missing ){
      sqlite3VdbeAddOp4Int(v, OP_OpenRead, 1, (int)it->table, 0, columns);
      sqlite3VdbeAddOp3(v, OP_NotExists, 1, sqlite3VdbeCurrentAddr(v)+2, first_key);
      sqlite3VdbeAddOp2(v, OP_Integer, 1, first_key+parts);
    }
    seek = sqlite3VdbeAddOp3(v, OP_SeekGE, 0, 0, first_key);
    sqlite3VdbeAddOp2(v, OP_Rowid, 0, 1);
  }else{
    seek = sqlite3VdbeAddOp4Int(v, OP_SeekGE, 1, 0, first_key, parts);
    loop = sqlite3VdbeAddOp4Int(v, OP_IdxGT, 1, 0, first_key, parts);
    beyond = loop;
    if( it->table ){
      sqlite3VdbeAddOp3(v, OP_DeferredSeek, 1, 0, 0);
      sqlite3VdbeAddOp2(v, OP_IdxRowid, 1, 1);
    }else sqlite3VdbeAddOp2(v, OP_Integer, 0, 1);
  }
  for(i=0; i<columns; i++){
    sqlite3VdbeAddOp3(v, OP_Column, from, i, i+2);
    if( missing ){
      sqlite3_value *value = sqlite3ValueNew(db);
      sqlite3ValueSetStr(value, -1, missing, SQLITE_UTF8, SQLITE_STATIC);
      sqlite3VdbeAppendP4(v, value, P4_MEM);
    }
  }
  sqlite3VdbeAddOp2(v, OP_ResultRow, 1, columns+1);
  if( !it->by_rowid ){
    sqlite3VdbeAddOp2(v, OP_Next, 1, loop);
    sqlite3VdbeJumpHere(v, beyond);
  }
  sqlite3VdbeJumpHere(v, seek);
  return end_program(v, columns+1);
}

/* Whether an index is whole, and in the order that a search relies on. This compares the values of the entries, and not
** their bytes as a search does. */
static int is_sorted(sqlite3 *db, const Lookup *it){
  Btree *tree = db->aDb[0].pBt;
  BtCursor *cursor = calloc(1, sqlite3BtreeCursorSize());
  KeyInfo *info = key_info(db, it, 0);
  UnpackedRecord *last[2];
  u8 *records[2] = { 0, 0 };
  int rc, empty = 0, now = 0, count = 0, i, sorted = 1;
  for(i=0; i<2; i++) last[i] = sqlite3VdbeAllocUnpackedRecord(info);
  sqlite3BtreeEnter(tree);
  rc = sqlite3BtreeBeginTrans(tree, 0, 0);
  if( rc==SQLITE_OK ) rc = sqlite3BtreeCursor(tree, it->index, 0, info, cursor);
  if( rc==SQLITE_OK ){
    rc = sqlite3BtreeFirst(cursor, &empty);
    if( empty ) rc = SQLITE_DONE;
    for(; rc==SQLITE_OK && sorted; count++, now = !now){
      if( (rc = load(cursor))!=SQLITE_OK || (rc = check_whole_record(cursor))!=SQLITE_OK ) break;
      records[now] = realloc(records[now], record_size+16);
      memcpy(records[now], record, record_size);
      memset(records[now]+record_size, 0, 16);
      last[now]->nField = info->nKeyField;
      sqlite3VdbeRecordUnpack((int)record_size, records[now], last[now]);
      for(i=0; count>0 && i<info->nKeyField; i++){
        int order;
        if( i>=last[0]->nField || i>=last[1]->nField ){ sorted = 0; break; }
        order = sqlite3MemCompare(&last[!now]->aMem[i], &last[now]->aMem[i], info->aColl[i]);
        if( info->aSortFlags[i] ) order = -order;
        if( order>0 ) sorted = 0;
        if( order!=0 ) break;
      }
      rc = sqlite3BtreeNext(cursor, 0);
    }
    sqlite3BtreeCloseCursor(cursor);
  }
  sqlite3BtreeCommit(tree);
  sqlite3BtreeLeave(tree);
  for(i=0; i<2; i++){ sqlite3DbFree(db, last[i]); free(records[i]); }
  sqlite3KeyInfoUnref(info);
  free(cursor);
  return sorted && rc==SQLITE_DONE;
}

/* The statement that an app would use to look up such rows. A rowid that has another name is a NULL in the row itself, and so
** it is here. */
static sqlite3_stmt *by_sql(sqlite3 *db, const Lookup *it){
  HashElem *e;
  for(e=sqliteHashFirst(&db->aDb[0].pSchema->tblHash); e; e=sqliteHashNext(e)){
    const Table *table = sqliteHashData(e);
    const Index *index = table->pIndex;
    sqlite3_stmt *statement;
    char *sql;
    int i;
    if( table->tnum!=(it->table ? it->table : it->index) ) continue;
    sql = sqlite3_mprintf("SELECT %s", it->table ? "rowid" : "0");
    for(i=0; i<table->nCol; i++){
      sql = i==table->iPKey ? sqlite3_mprintf("%z, NULL", sql) : sqlite3_mprintf("%z, \"%w\"", sql, table->aCol[i].zCnName);
    }
    sql = sqlite3_mprintf("%z FROM \"%w\"", sql, table->zName);
    if( it->by_rowid ){
      sql = sqlite3_mprintf("%z WHERE rowid = ?1", sql);
    }else{
      while( index && index->tnum!=it->index ) index = index->pNext;
      if( index==0 ) fail("a lookup by an index that isn't there");
      sql = sqlite3_mprintf("%z INDEXED BY \"%w\"", sql, index->zName);
      for(i=0; i<it->orders_size; i++){
        sql = sqlite3_mprintf("%z %s \"%w\" = ?%d", sql, i ? "AND" : "WHERE", table->aCol[index->aiColumn[i]].zCnName, i+1);
      }
    }
    if( sqlite3_prepare_v3(db, sql, -1, SQLITE_PREPARE_PERSISTENT, &statement, 0)!=SQLITE_OK ) fail(sqlite3_errmsg(db));
    sqlite3_free(sql);
    return statement;
  }
  fail("a lookup in a table that isn't there");
  return 0;
}

/* Programs that were made before, since many lookups have the same one. */
typedef struct Finder { Lookup it; int parts, has_order; sqlite3_stmt *statement; struct Finder *next; } Finder;
static Finder *finders;
static int found_order;             /* Whether the last lookup was in an index that is whole and in order */

static sqlite3_stmt *prepare(sqlite3 *db, const Lookup *it, const Part parts[], int count, int columns, const char *missing){
  Finder *one;
  sqlite3_stmt *statement;
  int i;
  for(one=finders; one; one=one->next){
    if( one->it.by_rowid==it->by_rowid && one->it.table==it->table && one->it.index==it->index && one->parts==count
     && one->it.orders_size==it->orders_size && memcmp(one->it.orders, it->orders, it->orders_size)==0 ) break;
  }
  if( one==0 ){
    one = malloc(sizeof *one);
    one->it = *it;
    one->parts = count;
    one->statement = missing ? finder(db, it, count, columns, missing) : by_sql(db, it);
    one->has_order = missing==0 || it->by_rowid || is_sorted(db, it);
    one->next = finders;
    finders = one;
  }
  statement = one->statement;
  found_order = one->has_order;
  for(i=0; i<count; i++){
    const Part *part = &parts[i];
    switch( part->kind ){
      case 1: sqlite3_bind_int64(statement, i+1, part->number); break;
      case 2: sqlite3_bind_double(statement, i+1, part->real); break;
      case 3: {
        /* As the file has it, whatever encoding that is */
        Mem *it = &((Vdbe*)statement)->aVar[i];
        sqlite3VdbeMemSetStr(it, (const char*)part->bytes, part->size, ENC(db), SQLITE_STATIC);
        break;
      }
      case 4: sqlite3_bind_blob(statement, i+1, part->size ? (const void*)part->bytes : "", part->size, SQLITE_STATIC); break;
      default: sqlite3_bind_null(statement, i+1);
    }
  }
  return statement;
}

static void drop_finders(void){
  while( finders ){
    Finder *one = finders;
    finders = one->next;
    sqlite3_finalize(one->statement);
    free(one);
  }
}

static sqlite3 *open_to_read(const char *path){
  sqlite3 *db;
  char *uri = sqlite3_mprintf("file:%s?immutable=1", path);
  if( sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY|SQLITE_OPEN_URI, 0)!=SQLITE_OK ) fail("can't open");
  sqlite3_free(uri);
  /* This finds out the encoding. It fails if the schema is damaged. */
  sqlite3_exec(db, "SELECT 1 FROM sqlite_schema", 0, 0, 0);
  return db;
}

static int parts_of_lookup(const Lookup *it, Part parts[]){
  if( !it->by_rowid ) return parts_of(it->key, parts);
  memset(parts, 0, sizeof *parts);
  parts->kind = 1;
  parts->number = it->rowid;
  return 1;
}

static void look_up(const char *path, const char *keys, int columns, int together, int show){
  static const char missing[] = "missing";
  sqlite3 *db = open_to_read(path);
  size_t size;
  u8 *all = load_file(keys, &size);
  const u8 *z = all;
  long number, count = count_lookups(all, size);
  Answer answer;
  /* As in `tables`, whether the header is right */
  int rc = sqlite3BtreeBeginTrans(db->aDb[0].pBt, 0, 0);
  fprintf(out, "%s:", strrchr(path, '/') ? strrchr(path, '/')+1 : path);
  if( rc==SQLITE_OK ) sqlite3BtreeCommit(db->aDb[0].pBt);
  else{ fprintf(out, " %s", rc==SQLITE_NOTADB ? "not a database" : ending(rc)); count = 0; }
  putc('\n', out);
  for(number=0; number<count; number++){
    Part parts[200];
    Lookup it;
    sqlite3_stmt *statement;
    int i, stored, is_there;
    z = next_lookup(z, &it);
    i = parts_of_lookup(&it, parts);
    statement = prepare(db, &it, parts, i, columns, missing);
    begin_lookup(&answer, number, together, show);
    is_there = 0;
    while( (rc = step(statement))==SQLITE_ROW ){
      Vdbe *v = (Vdbe*)statement;
      Mem *row = v->pResultRow;
      is_there = it.by_rowid && v->aMem[columns+3].u.i!=0;
      if( !it.by_rowid && (rc = check_whole_record(v->apCsr[1]->uc.pCursor))!=SQLITE_OK ) break;
      if( v->apCsr[0] && (rc = check_whole_record(v->apCsr[0]->uc.pCursor))!=SQLITE_OK ) break;
      add_rowid(&answer, row[0].u.i);
      for(i=1, stored=0; i<=columns; i++) stored += add_mem(&answer, &row[i], missing);
      end_row(&answer, stored);
    }
    sqlite3_reset(statement);
    if( rc!=SQLITE_DONE ) drop_finders();  /* SQLite would now prepare them anew. */
    end_lookup(&answer, number, count-1, together, is_there, ending(rc), found_order);
  }
  drop_finders();
  sqlite3_close(db);
  free(all);
}

/* The same with the functions that an app calls. */
static u64 sum_of_row(sqlite3_stmt *statement, int columns){
  u64 sum = sqlite3_column_int64(statement, 0);
  int i;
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
  return sum;
}

static void time_lookups(const char *path, const char *keys, int times, int columns){
  sqlite3 *db = open_to_read(path);
  size_t size;
  u8 *all = load_file(keys, &size);
  u64 rows = 0, sum = 0;
  while( times-- ){
    const u8 *z = all;
    while( z<all+size ){
      Part parts[200];
      Lookup it;
      sqlite3_stmt *statement;
      z = next_lookup(z, &it);
      statement = prepare(db, &it, parts, parts_of_lookup(&it, parts), 0, 0);
      while( sqlite3_step(statement)==SQLITE_ROW ){ rows++; sum += sum_of_row(statement, columns); }
      sqlite3_reset(statement);
    }
  }
  fprintf(out, "%llu %llu\n", rows, sum);
  drop_finders();
  sqlite3_close(db);
  free(all);
}

/* ---- Making lookups: rowids and entries that a file has, others that are nearly the same, and any others */

typedef struct Source { const Table *table; const Index *index; int count, room; i64 *rowids; u8 **entries; int *sizes; } Source;

/* Whether parts_of can take this record apart */
static int is_whole(const u8 *z, i64 size){
  u32 header, place, type;
  i64 body;
  int count = 0;
  if( size<3 || (z[0]>=128 && z[1]>=128) ) return 0;
  place = getVarint32(z, header);
  if( header<=place || header>=size ) return 0;
  for(body=header; place<header; count++){
    if( z[place]>=128 && z[place+1]>=128 && z[place+2]>=128 ) return 0;
    place += getVarint32(z+place, type);
    if( type==10 || type==11 ) return 0;
    body += sqlite3VdbeSerialTypeLen(type);
  }
  return place==header && body==size && count<=200;
}

static u32 random_state;
static u32 chance(u32 below){
  random_state = random_state*1664525+1013904223;
  return (u32)(((u64)(random_state>>8)*below)>>24);
}
static i64 any_number(void){
  u64 bits = (u64)chance(1<<24)<<48 ^ (u64)chance(1<<24)<<24 ^ chance(1<<24);
  return chance(2) ? (i64)bits>>chance(64) : (i64)chance(1000)-500;
}

static void read_source(sqlite3 *db, Source *it, int most){
  Btree *tree = db->aDb[0].pBt;
  BtCursor *cursor = calloc(1, sqlite3BtreeCursorSize());
  KeyInfo *info = 0;
  Pgno root = it->index ? it->index->tnum : it->table->tnum;
  int rc, empty = 0, seen = 0, is_open;
  if( it->index ) info = sqlite3KeyInfoAlloc(db, 1, 0);
  sqlite3BtreeEnter(tree);
  if( sqlite3BtreeBeginTrans(tree, 0, 0)!=SQLITE_OK ) fail("can't begin");
  rc = sqlite3BtreeCursor(tree, root, 0, info, cursor);
  is_open = rc==SQLITE_OK;
  if( is_open ) rc = sqlite3BtreeFirst(cursor, &empty);
  while( rc==SQLITE_OK && !empty ){
    /* If there are too many, each has the same chance to be kept. */
    int at = it->count<most ? it->count++ : (int)chance(++seen+most);
    if( at<most ){
      if( it->count>it->room ){
        it->room = 2*it->count+16;
        it->rowids = realloc(it->rowids, it->room*sizeof *it->rowids);
        it->entries = realloc(it->entries, it->room*sizeof *it->entries);
        it->sizes = realloc(it->sizes, it->room*sizeof *it->sizes);
      }
      if( it->index ){
        if( load(cursor)!=SQLITE_OK || !is_whole(record, record_size) ){
          if( !seen ) it->count--;
          break;
        }
        if( seen ) free(it->entries[at]);
        it->entries[at] = malloc(record_size ? record_size : 1);
        memcpy(it->entries[at], record, record_size);
        it->sizes[at] = (int)record_size;
      }else it->rowids[at] = sqlite3BtreeIntegerKey(cursor);
    }
    rc = sqlite3BtreeNext(cursor, 0);
  }
  if( is_open ) sqlite3BtreeCloseCursor(cursor);
  sqlite3BtreeCommit(tree);
  sqlite3BtreeLeave(tree);
  sqlite3KeyInfoUnref(info);
  free(cursor);
}

static u8 made[100000];             /* The record that is being made, and what its values have */
static u8 types[2000], bodies[90000];
static int types_size, bodies_size;

static void put_type(u64 type){ types_size += sqlite3PutVarint(types+types_size, type); }
static void put_number(i64 number){
  int width = chance(3), i, bytes;
  static const int widths[] = { 1, 2, 3, 4, 6, 8 };
  if( (number==0 || number==1) && chance(2) ){ put_type(8+number); return; }
  /* SQLite takes the shortest, but reads any. */
  for(i=0; i<5; i++){
    bytes = widths[i];
    if( number>=-((i64)1<<(8*bytes-1)) && number<((i64)1<<(8*bytes-1)) && width--<=0 ) break;
  }
  bytes = widths[i];
  put_type(i+1);
  for(i=bytes-1; i>=0; i--) bodies[bodies_size++] = (u8)(number>>(8*i));
}
static void put_real(double real){
  u64 bits;
  int i;
  memcpy(&bits, &real, 8);
  put_type(7);
  for(i=7; i>=0; i--) bodies[bodies_size++] = (u8)(bits>>(8*i));
}
static void put_bytes(int is_text, const u8 *z, int size){
  put_type(2*(u64)size+12+is_text);
  memcpy(bodies+bodies_size, z, size);
  bodies_size += size;
}

/* A value that is nearly the same, or has another type. */
static void put_changed(const Part *it){
  u8 text[30000];
  int size = it->size<20000 ? it->size : 20000;
  if( it->bytes ) memcpy(text, it->bytes, size);
  switch( chance(8) ){
    case 0: put_type(0); return;
    case 1: put_number(any_number()); return;
    case 2: put_real(chance(2) ? any_number()/8.0 : (double)any_number()); return;
    default: break;
  }
  switch( it->kind ){
    case 1:
      switch( chance(4) ){
        case 0: put_real((double)it->number); return;
        case 1: put_real((double)it->number+0.5); return;
        default: put_number(chance(2) ? it->number+(it->number<LARGEST_INT64) : it->number-(it->number>SMALLEST_INT64)); return;
      }
    case 2:
      if( chance(2) && it->real>-9e18 && it->real<9e18 ){ put_number((i64)it->real); return; }
      put_real(it->real*(1+(chance(3)-1.0)*2.220446049250313e-16));
      return;
    case 3: case 4: {
      int at = size ? (int)chance(size) : 0;
      switch( chance(7) ){
        case 0: if( size ) text[at] ^= 32; break;
        case 1: text[size++] = ' '; break;
        case 2: if( size ) size--; break;
        case 3: if( size ) text[at] = (u8)chance(256); break;
        case 4: text[size++] = 0; break;
        case 5: size = at; break;
        default: put_bytes(it->kind==4, text, size); return;
      }
      put_bytes(it->kind==3, text, size);
      return;
    }
    default: put_number(0);
  }
}

static void write_u32(u32 number, FILE *file){ fwrite(&number, 4, 1, file); }

static void make_keys(const char *path, const char *keys, int count, int seed){
  sqlite3 *db = open_to_read(path);
  Source *sources = 0;
  int many = 0, i;
  HashElem *element;
  FILE *file = fopen(keys, "wb");
  if( file==0 ) fail("can't write the keys");
  random_state = (u32)seed*2654435761u;
  for(element=sqliteHashFirst(&db->aDb[0].pSchema->tblHash); element; element=sqliteHashNext(element)){
    const Table *table = sqliteHashData(element);
    const Index *index;
    if( !IsOrdinaryTable(table) ) continue;
    sources = realloc(sources, (many+1)*sizeof *sources);
    memset(&sources[many], 0, sizeof *sources);
    if( HasRowid(table) ) sources[many++].table = table;
    for(index=table->pIndex; index; index=index->pNext){
      /* Ours has only SQLite's own collations, and two of them only for UTF-8. */
      for(i=0; i<index->nKeyCol; i++){
        const char *name = index->azColl[i];
        if( sqlite3StrICmp(name, "BINARY")==0 ) continue;
        if( ENC(db)!=SQLITE_UTF8 || (sqlite3StrICmp(name, "NOCASE") && sqlite3StrICmp(name, "RTRIM")) ) break;
      }
      if( i<index->nKeyCol || index->nKeyCol>100 ) continue;
      sources = realloc(sources, (many+1)*sizeof *sources);
      memset(&sources[many], 0, sizeof *sources);
      sources[many].table = table;
      sources[many++].index = index;
    }
  }
  if( many==0 ){ fprintf(out, "nothing to look up\n"); return; }
  for(i=0; i<many; i++) read_source(db, &sources[i], 200000);
  for(i=0; i<count; i++){
    Source *from = &sources[chance(many)];
    const Index *index = from->index;
    int k, parts, has = 0, is_changed = chance(10)<4, at = from->count ? (int)chance(from->count) : 0;
    Part values[200];
    if( index==0 ){
      i64 rowid = from->count && chance(10) ? from->rowids[at] : any_number();
      if( is_changed && rowid<LARGEST_INT64 ) rowid++;
      putc('r', file);
      write_u32(from->table->tnum, file);
      fwrite(&rowid, 8, 1, file);
      continue;
    }
    parts = 1+(chance(3) ? (int)chance(index->nKeyCol) : index->nKeyCol-1);
    if( from->count ){
      has = parts_of(from->entries[at], values);
    }
    types_size = bodies_size = 0;
    for(k=0; k<parts; k++){
      Part *it = &values[k];
      if( k>=has ){ put_number(any_number()); continue; }
      if( it->size>20000 || bodies_size>60000 ){ put_type(0); continue; }
      if( is_changed && k==parts-1 ){ put_changed(it); continue; }
      switch( it->kind ){
        case 1: put_number(it->number); break;
        case 2: put_real(it->real); break;
        case 3: put_bytes(1, it->bytes, it->size); break;
        case 4: put_bytes(0, it->bytes, it->size); break;
        default: put_type(0);
      }
    }
    k = types_size+1<128 ? 1 : 2;
    k = sqlite3PutVarint(made, types_size+k);
    memcpy(made+k, types, types_size);
    memcpy(made+k+types_size, bodies, bodies_size);
    putc('e', file);
    write_u32(HasRowid(from->table) && chance(5) ? from->table->tnum : 0, file);
    write_u32(index->tnum, file);
    putc(index->nKeyCol, file);
    for(at=0; at<index->nKeyCol; at++){
      const char *name = index->azColl[at];
      int collation = sqlite3StrICmp(name, "BINARY")==0 ? 0 : sqlite3StrICmp(name, "NOCASE")==0 ? 1 : 2;
      putc(2*collation+(index->aSortOrder[at]&KEYINFO_ORDER_DESC), file);
    }
    write_u32(k+types_size+bodies_size, file);
    fwrite(made, 1, k+types_size+bodies_size, file);
  }
  if( fclose(file)!=0 ) fail("can't write the keys");
  for(i=0; i<many; i++){
    int k;
    if( sources[i].index ) for(k=0; k<sources[i].count; k++) free(sources[i].entries[k]);
    free(sources[i].entries); free(sources[i].rowids); free(sources[i].sizes);
  }
  free(sources);
  sqlite3_close(db);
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
  while( times-- ){
    sqlite3 *db;
    sqlite3_stmt *statement;
    if( sqlite3_open_v2(file, &db, SQLITE_OPEN_READONLY, 0)!=SQLITE_OK ) fail("can't open");
    statement = reader(db, root, 0, columns, 0);
    while( sqlite3_step(statement)==SQLITE_ROW ){
      count++;
      sum += sum_of_row(statement, columns);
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
  if( strcmp(command, "keys")==0 && argc==6 ){ make_keys(argv[2], argv[3], atoi(argv[4]), atoi(argv[5])); return 0; }
  if( strcmp(command, "time-lookups")==0 && argc==6 ){ time_lookups(argv[2], argv[3], atoi(argv[4]), atoi(argv[5])); return 0; }
  if( argc>6 && argc%2==1 && (strcmp(command, "lookups")==0 || strcmp(command, "show-lookups")==0) ){
    sqlite3_config(SQLITE_CONFIG_PCACHE2, &cache);
    for(i=5; i<argc; i+=2) look_up(argv[i], argv[i+1], atoi(argv[2]), atoi(argv[4]), command[0]=='s');
    return 0;
  }
  /* How much ours reads at once makes no difference here. */
  if( argc>4 && (strcmp(command, "values")==0 || strcmp(command, "show")==0) ){ columns = atoi(argv[2]); first = 4; }
  else if( strcmp(command, "roots")!=0 && strcmp(command, "rows")!=0 ){
    fail("usage: roots|rows FILE..., values|show COLUMNS ENOUGH FILE..., keys FILE KEYS COUNT SEED, "
         "lookups|show-lookups COLUMNS ENOUGH TOGETHER (FILE KEYS)..., time FILE ROOT TIMES, time-values FILE ROOT TIMES COLUMNS, "
         "or time-lookups FILE KEYS TIMES COLUMNS");
  }
  sqlite3_config(SQLITE_CONFIG_PCACHE2, &cache);
  for(i=first; i<argc; i++) tables(argv[i], strcmp(command, "rows")==0 || strcmp(command, "show")==0, columns);
  return 0;
}
