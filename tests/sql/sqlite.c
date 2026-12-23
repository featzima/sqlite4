/* SQLite's side of the tests about SQL's text. It includes SQLite's source, to ask its tokenizer and its parser.
**
**   sqlite tokens FILE...       the command of src/main.rt, beside this file
**   sqlite columns FILE STORED  runs each text of FILE in an empty database, and says what SQLite then knows of its tables.
**                               It writes the text that the database keeps for each of them to STORED, and behind it those
**                               of its indexes.
*/
#include "sqlite3.c"
#include "columns.h"

static void fail(const char *what){
  fprintf(stderr, "sqlite sql: %s\n", what);
  exit(1);
}

/* Reads a file, and puts a zero byte behind it. */
static char *read_file(const char *path, size_t *size){
  FILE *file = fopen(path, "rb");
  char *all;
  if( file==0 || fseek(file, 0, SEEK_END)!=0 ) fail("can't read a file");
  *size = (size_t)ftell(file);
  rewind(file);
  all = malloc(*size+1);
  if( fread(all, 1, *size, file)!=*size ) fail("can't read a file");
  all[*size] = 0;
  fclose(file);
  return all;
}

static int letter(const u8 *z, int kind){
  switch( kind ){
    case TK_SPACE: return 's';     case TK_COMMENT: return 'c';   case TK_STRING: return 't';  case TK_BLOB: return 'b';
    case TK_INTEGER: return 'i';   case TK_FLOAT: return 'f';     case TK_QNUMBER: return 'g'; case TK_VARIABLE: return 'v';
    case TK_MINUS: return '-';     case TK_PTR: return 'a';       case TK_LP: return '(';      case TK_RP: return ')';
    case TK_SEMI: return ';';      case TK_PLUS: return '+';      case TK_STAR: return '*';    case TK_SLASH: return '/';
    case TK_REM: return '%';       case TK_EQ: return '=';        case TK_NE: return '!';      case TK_LT: return '<';
    case TK_LE: return 'l';        case TK_LSHIFT: return 'L';    case TK_GT: return '>';      case TK_GE: return 'G';
    case TK_RSHIFT: return 'R';    case TK_BITOR: return '|';     case TK_CONCAT: return 'C';  case TK_BITAND: return '&';
    case TK_BITNOT: return '~';    case TK_COMMA: return ',';     case TK_DOT: return '.';     case TK_ILLEGAL: return '?';
    default: return *z=='"' || *z=='`' || *z=='[' ? 'q' : 'w';  /* a name, or a keyword */
  }
}

static void tokens(const char *path){
  size_t size;
  char *all = read_file(path, &size), *text;
  for(text=all; text<all+size; text+=strlen(text)+1){
    const u8 *z = (const u8*)text;
    while( *z ){
      int kind;
      i64 n = sqlite3GetToken(z, &kind);
      printf("%c%lld", letter(z, kind), (long long)n);
      z += n;
    }
    putchar('\n');
  }
  free(all);
}

/* What a default is, if it is written as nothing but a value. */
static int written(const Expr *expr, const char **text, size_t *size, char *space){
  int negative = 0;
  *text = "";
  *size = 0;
  if( expr==0 ) return 0;
  while( expr->op==TK_UPLUS || expr->op==TK_SPAN ) expr = expr->pLeft;
  if( expr->op==TK_UMINUS && (expr->pLeft->op==TK_INTEGER || expr->pLeft->op==TK_FLOAT) ){
    negative = 1;
    expr = expr->pLeft;
  }
  switch( expr->op ){
    case TK_NULL: return 0;
    case TK_INTEGER: case TK_FLOAT:
      if( ExprHasProperty(expr, EP_IntValue) ) sprintf(space, "%s%d", negative ? "-" : "", expr->u.iValue);
      else snprintf(space, 1000, "%s%s", negative ? "-" : "", expr->u.zToken);
      *text = space;
      *size = strlen(space);
      return 1;
    case TK_TRUEFALSE:
      *text = sqlite3ExprTruthValue(expr) ? "1" : "0";
      *size = 1;
      return 1;
    case TK_STRING:
      *text = expr->u.zToken;
      *size = strlen(*text);
      return 2;
    case TK_BLOB:
      *text = expr->u.zToken+2;
      *size = strlen(*text)-1;
      return 3;
    default: return 4;
  }
}

static int compare_bytes(void *unused, int size, const void *one, int other_size, const void *other){
  int order = memcmp(one, other, size<other_size ? size : other_size);
  return order ? order : size-other_size;
}

/* The numbers that sqlite4.h has for collations. */
static int collation(const char *name){
  static const char *const names[] = { "BINARY", "NOCASE", "RTRIM" };
  int i;
  for(i=0; i<3; i++) if( name==0 || sqlite3StrICmp(name, names[i])==0 ) return i;
  return 3;
}

static void print_index(const Index *index){
  int i;
  begin_index(IsPrimaryKeyIndex(index) && !HasRowid(index->pTable));
  for(i=0; i<index->nKeyCol; i++) print_sorted(index->aiColumn[i], collation(index->azColl[i]), index->aSortOrder[i]&KEYINFO_ORDER_DESC);
  end_index();
}

/* The indexes that SQLite makes itself, by the numbers at the ends of their names. */
static void print_own_indexes(const Table *table){
  const Index *index;
  int number, found = 1;
  for(number=1; found; number++){
    found = 0;
    for(index=table->pIndex; index; index=index->pNext){
      if( index->idxType==SQLITE_IDXTYPE_APPDEF || atoi(strrchr(index->zName, '_')+1)!=number ) continue;
      print_index(index);
      found = 1;
    }
  }
}

/* The indexes of a table that somebody made. One is no help if it has expressions, or only some rows. */
static void other_indexes(sqlite3 *db, const Table *table, FILE *out){
  sqlite3_stmt *list;
  if( sqlite3_prepare_v2(db, "SELECT name, sql FROM main.sqlite_schema WHERE type='index' AND tbl_name=? COLLATE nocase AND sql IS NOT NULL",
                         -1, &list, 0)!=SQLITE_OK ) fail(sqlite3_errmsg(db));
  sqlite3_bind_text(list, 1, table->zName, -1, SQLITE_STATIC);
  while( sqlite3_step(list)==SQLITE_ROW ){
    const char *sql = (const char*)sqlite3_column_text(list, 1);
    const Index *index = sqlite3FindIndex(db, (const char*)sqlite3_column_text(list, 0), "main");
    if( index==0 ) fail("SQLite doesn't know its own index");
    fwrite(sql, 1, strlen(sql)+1, out);
    if( index->pPartIdxWhere || index->aColExpr ) printf("no index");
    else print_index(index);
    putchar('\n');
  }
  sqlite3_finalize(list);
}

static void columns(const char *path, const char *stored){
  size_t size;
  char *all = read_file(path, &size), *text;
  FILE *out = fopen(stored, "wb");
  if( out==0 ) fail("can't write a file");
  for(text=all; text<all+size; text+=strlen(text)+1){
    sqlite3 *db;
    sqlite3_stmt *list;
    if( sqlite3_open(":memory:", &db)!=SQLITE_OK ) fail("no database");
    sqlite3_create_collation(db, "mine", SQLITE_UTF8, 0, compare_bytes);
    sqlite3_create_collation(db, "other", SQLITE_UTF8, 0, compare_bytes);
    sqlite3_exec(db, text, 0, 0, 0);
    if( sqlite3_get_autocommit(db)==0 ) sqlite3_exec(db, "COMMIT", 0, 0, 0);
    if( sqlite3_prepare_v2(db, "SELECT name, sql FROM main.sqlite_schema WHERE type='table' AND name NOT LIKE 'sqlite\\_%' ESCAPE '\\'",
                           -1, &list, 0)!=SQLITE_OK ) fail(sqlite3_errmsg(db));
    while( sqlite3_step(list)==SQLITE_ROW ){
      const char *sql = (const char*)sqlite3_column_text(list, 1);
      Table *table = sqlite3FindTable(db, (const char*)sqlite3_column_text(list, 0), "main");
      int i;
      if( table==0 ) fail("SQLite doesn't know its own table");
      fwrite(sql, 1, strlen(sql)+1, out);
      if( IsVirtual(table) ){ puts("no table"); continue; }
      printf("%d", (HasRowid(table) ? 0 : 1) + (table->tabFlags&TF_Strict ? 2 : 0));
      for(i=0; i<table->nCol; i++){
        Column *column = &table->aCol[i];
        const char *type = sqlite3ColumnType(column, ""), *value;
        char space[1000];
        size_t value_size;
        int generated = (column->colFlags&COLFLAG_VIRTUAL ? 4 : 0) + (column->colFlags&COLFLAG_STORED ? 8 : 0);
        int kind = written(generated ? 0 : sqlite3ColumnExpr(table, column), &value, &value_size, space);
        print_column((const u8*)column->zCnName, strlen(column->zCnName), (const u8*)type, strlen(type), column->affinity,
          generated + (column->notNull ? 1 : 0) + (table->iPKey==i ? 2 : 0) + (column->colFlags&COLFLAG_PRIMKEY ? 16 : 0)
            + 32*collation(sqlite3ColumnColl(column)),
          kind, (const u8*)value, value_size);
      }
      print_own_indexes(table);
      putchar('\n');
      other_indexes(db, table, out);
    }
    sqlite3_finalize(list);
    sqlite3_close(db);
  }
  if( fclose(out)!=0 ) fail("can't write a file");
  free(all);
}

int main(int argc, char **argv){
  int i;
  if( argc>2 && strcmp(argv[1], "tokens")==0 ){
    for(i=2; i<argc; i++) tokens(argv[i]);
  }else if( argc==4 && strcmp(argv[1], "columns")==0 ){
    columns(argv[2], argv[3]);
  }else{
    fail("usage: sqlite tokens FILE..., or sqlite columns FILE STORED");
  }
  if( fflush(stdout)!=0 ) fail("can't write");
  return 0;
}
