-- Makes the database of integration_test/: sqlite3 assets/values.db < tool/values.sql
PRAGMA page_size = 1024;
PRAGMA encoding = 'UTF-16le';
PRAGMA user_version = -7;
CREATE TABLE kinds(id INTEGER PRIMARY KEY, i INTEGER, r REAL, t TEXT, b BLOB, n);
INSERT INTO kinds VALUES
  (-9223372036854775808, 9223372036854775807, 1.7976931348623157e308, '', x'', NULL),
  (-1, -9223372036854775808, -5e-324, 'Größe 数 😀', x'00FF', -0.1),
  (0, 0, 0, 'a', zeroblob(5000), 281474976710656),
  (4294967296, -1, 2, printf('%.4000c', 'x'), x'01', 'text');
ALTER TABLE kinds ADD COLUMN later TEXT DEFAULT 'added';
CREATE TABLE many(square);
WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 30000) INSERT INTO many SELECT i * i FROM n;
