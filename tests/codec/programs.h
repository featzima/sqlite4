/* Small programs for SQLite's virtual machine, made by hand. The file that includes this has included sqlite3.c, and has
** `fail`, which reports a problem and ends the program. */

static Parse parse;

static Vdbe *start_program(sqlite3 *db, int registers, int cursors, int parameters){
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

/* A program made by hand gives SQLITE_ERROR for every error, and keeps the real one. */
static int step(sqlite3_stmt *statement){
  int status = sqlite3_step(statement);
  return status==SQLITE_ERROR ? ((Vdbe*)statement)->rc : status;
}
