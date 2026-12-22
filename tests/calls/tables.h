/* What codec.c needs of tables.c */

/* Runs a command that is about tables. Returns 0 if there is none with this name. */
int run_on_tables(int argc, char **argv);

/* Opens a database, reads its first table and frees everything. */
void read_first_table(const char *path);
