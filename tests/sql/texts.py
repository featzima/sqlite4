"""Makes texts of SQL for run.sh, beside this file. Each has a zero byte behind it.

  texts.py tokens OUTPUT SEED COUNT    random texts from the pieces that tokens are made of
  texts.py tables OUTPUT SEED COUNT    random CREATE TABLE statements, some with a CREATE INDEX or an ALTER TABLE behind them.
                                       Not all are right.
  texts.py suite FOLDER OUTPUT WHAT    the texts of SQLite's own tests. WHAT is `tokens` or `tables`.
"""
import random
import re
import sys
from pathlib import Path

WORDS = """a b c id x1 _y $z t name key desc asc action always generated without strict rowid integer text any blob real int no
row first last match set current begin end of if offset plan query temp view virtual stored cast replace with abort fail
Ärger 名 naïve ab$c ROWID Key Ab""".split()
PIECES = ["'", '"', "`", "[", "]", "''", '""', "(", ")", ";", ",", ".", "+", "-", "--", "->", "->>", "*", "/", "/*", "*/", "/**/", "%",
          "=", "==", "<", "<=", "<>", "<<", ">", ">=", ">>", "!", "!=", "|", "||", "&", "~", "?", "?1", "?12", ":a", "@b", "$c", "#1",
          "$a::b(c)", "$a::", "::", "$a(b c)", "$a(b", ":", "x'", "X'0", "x'0a'", "x'0'", "x'0g'", "0x", "0x1", "0XfF", "0x1_2", "1", "12",
          "1_2", "1__2", "1_", "1.", ".5", "1.5", "1e", "1e5", "1E+5", "1e-", "1.5e-5", "1.e5", "1a", "0x1g", "e5", "_", "\\", "^",
          "{", "}", "\ufeff", "\x01", "\x7f", "\x0b", "\x0c", "\xa0", "é"]
SPACES = [" ", " ", " ", "\n", "\t", "  ", "\r\n", " -- c'(\n", "/* ) , */", ""]

TYPES = ["INTEGER", "integer", "Integer", "INT", "TEXT", "text", "BLOB", "REAL", "ANY", "any", "NUMERIC", '"INTEGER"', "[integer]",
         "'int'", "`text`", '"in""t"', '""', "''", '"any"', "[one] two", '"one" "two"', "VARCHAR(20)", "varchar ( 20 , 3 )",
         "DECIMAL(10, -5)", "DOUBLE PRECISION", "FLOATING POINT", "CHARINT", "XBLOBX", "clobber", "character varying(+7)",
         "UNSIGNED BIG INT", "DATETIME", "BOOLEAN", "REALBLOB", "blobreal", "doubfloa", "FLOAT TEXT", "tExT blob", "generated",
         "INT GENERATED", "always", "point", "ints", "in t", "INT/*c*/EGER", "INTEGER --x\n", "IN", "i", "'a b'", "INT(5)",
         "STRING", "bigint unsigned", "INTEGER(8)", "Ärger", "key desc", "temp view"]
VALUES = ["5", "0", "007", "2147483647", "2147483648", "9223372036854775807", "9223372036854775808", "0x10", "0XfF", "0x7fffffff",
          "0x80000000", "0x8000000000000000", "0xffffffffffffffff", "00000000000000000000005", "1.5", ".5", "5.", "1e3", "1.50e-2", "1_000",
          "1_0.2_5", "0x1_f", "'abc'", "'it''s'", "''", "' 12 '", "'1e2'", "x'0aFF'", "X''", "NULL", "null", "CURRENT_TIME",
          "current_date", "CURRENT_TIMESTAMP"]
NAMES_AS_VALUES = ["TRUE", "false", "abc", '"abc"', "[a b]", "`x`", '"true"', "key", "'q'"]
# Without `5 IS NULL`. SQLite makes a 0 of that at once, while ours only says that it is an expression.
EXPRESSIONS = ["1+2", "'a' || 'b'", "abs(-5)", "5 COLLATE nocase", "- -5", "- + -5", "-(+(+5))", "+(-(5))", "-(-5)", "+(+5)", "-(+5)", "(5)", "((-5))", "-(5)", "+(-5)",
               "+-5", "NOT 1", "random()", "true", "(FALSE)", "('x')", "cast(5 as text)", "-'5'", "-x'00'", "-true",
               "-NULL", "~5", "5 -- )\n", "/* ( */ 5", "'(' || ')'"]
COLLATIONS = ["nocase", "BINARY", '"rtrim"', "'nocase'", "NoCase", "RTRIM", "binary", "mine", "Mine", "[other]"]
CONFLICT = ["", "", "", " ON CONFLICT ABORT", " on conflict replace", " ON CONFLICT ROLLBACK"]


class Maker:
    def __init__(self, seed):
        self.random = random.Random(seed)

    def one(self, words):
        return self.random.choice(words)

    def maybe(self, chance):
        return self.random.random() < chance

    def name(self, words=WORDS):
        word = self.one(words)
        if self.maybe(0.35):
            word = self.one([word, word + " x", word + "(", word + ",", word + "''", word + "'", "(" + word, word + '"', word + "]", "a--b"])
            left, right = self.one(['""', "''", "``", "[]"])
            if left == "[":
                return "[" + word.replace("]", "") + "]"
            return left + word.replace(left, left + left) + right
        return word

    def spaced(self, *words):
        """Puts something between the words that SQLite skips."""
        return "".join(word + (self.one(SPACES[:-1]) if self.maybe(0.15) else " ") for word in words if word)

    def cased(self, text):
        return text.lower() if self.maybe(0.2) else text

    def default(self):
        kind = self.random.randrange(6)
        if kind < 2:
            return self.one(VALUES)
        if kind == 2:
            return self.one(["-", "+", "- ", "+ "]) + self.one(VALUES)
        if kind == 3:
            return self.one(NAMES_AS_VALUES)
        inner = self.one(EXPRESSIONS + [self.one(["", "-", "+"]) + self.one(VALUES)])
        return self.spaced("(", inner, ")")

    def constraint(self):
        make = self.one([
            lambda: "PRIMARY KEY" + self.one(["", "", " ASC", " DESC"]) + self.one(CONFLICT) + self.one(["", "", "", " AUTOINCREMENT"]),
            lambda: "NOT NULL" + self.one(CONFLICT),
            lambda: "NOT NULL" + self.one(CONFLICT),
            lambda: "NULL" + self.one(CONFLICT),
            lambda: "UNIQUE" + self.one(CONFLICT),
            lambda: "CHECK(" + self.one(["1", "a IS NOT NULL", "a <> ')'", "(1) AND (2)", "a IN (1, 2)"]) + ")",
            lambda: "DEFAULT " + self.default(),
            lambda: "DEFAULT " + self.default(),
            lambda: "DEFAULT " + self.default(),
            lambda: "COLLATE " + self.one(COLLATIONS),
            lambda: "REFERENCES " + self.name() + self.one(["", "(a)", '("a b")']) + self.one(["", " ON DELETE SET NULL", " ON UPDATE CASCADE",
                " ON DELETE SET DEFAULT ON UPDATE NO ACTION", " MATCH full", " ON DELETE RESTRICT"]) + self.one(["", "", " DEFERRABLE",
                " NOT DEFERRABLE", " DEFERRABLE INITIALLY DEFERRED", " NOT DEFERRABLE INITIALLY IMMEDIATE"]),
            lambda: self.one(["", "GENERATED ALWAYS ", "generated /*x*/ always "]) + "AS (" + self.one(["1", "a", "a+(1)", "'x)'"]) + ")" +
                self.one(["", "", " STORED", " VIRTUAL", " stored"]),
        ])
        name = "CONSTRAINT " + self.name() + " " if self.maybe(0.08) else ""
        return self.cased(name + make())

    def column(self):
        kind = "" if self.maybe(0.15) else self.one(TYPES) if self.maybe(0.7) else self.spaced(*(self.name() for _ in range(self.random.randint(1, 3))))
        many = self.one([0, 0, 1, 1, 1, 2, 3])
        return self.spaced(self.name(), kind, *(self.constraint() for _ in range(many)))

    def sorted(self, columns):
        text = self.one([*columns, *columns, "a"])
        if self.maybe(0.05):
            text = self.one(['"%s"', "'%s'", "`%s`", "[%s]"]) % text.strip("\"'`[]")
        if self.maybe(0.05):
            text = f"({text})"
        while self.maybe(0.3):
            text += self.one([" COLLATE ", " collate ", "COLLATE/**/"]) + self.one(COLLATIONS)
            if self.maybe(0.1):
                text = self.one(["(%s)", "( ( %s))"]) % text
        return text + self.one(["", "", "", " DESC", " ASC", " desc"])

    def names(self, columns):
        return self.one([", ", ", ", ",", " /*,*/ , "]).join(self.sorted(columns) for _ in range(self.one([1, 1, 1, 2, 3])))

    def index(self, table, columns):
        parts = self.names(columns)
        if self.maybe(0.1):
            parts = self.one(["lower(%s)", "%s, 1", "%s + 1", "%s || 'x'", "a, %s IS NULL", "-%s", "null, %s", "%s, 'x'", "%s, \"x\"", "(%s) + 1"]) % parts
        return self.spaced("CREATE", self.one(["", "", "UNIQUE"]), "INDEX", self.one(["", "", "IF NOT EXISTS"])) + self.spaced(
            self.one(["", "", "main."]) + self.name() + "x", "ON", table) + "(" + parts + self.one([")", ")", ") ", ") -- x"]) + (
            self.one([" WHERE a > 1", " where a is not null", " WHERE 1"]) if self.maybe(0.1) else "")

    def table_constraint(self, columns):
        text = self.one([
            lambda: "PRIMARY KEY(" + self.names(columns) + self.one(["", "", " AUTOINCREMENT"]) + ")" + self.one(CONFLICT),
            lambda: "PRIMARY KEY (" + self.names(columns) + ")",
            lambda: "UNIQUE(" + self.names(columns) + ")" + self.one(CONFLICT),
            lambda: "CHECK(1 <> ',')",
            lambda: "FOREIGN KEY(" + self.one(columns) + ") REFERENCES o(p)" + self.one(["", " ON DELETE CASCADE"]),
        ])()
        return self.cased(("CONSTRAINT " + self.name() + " " if self.maybe(0.1) else "") + text)

    def table(self):
        """A statement, and maybe a second one that adds a column or drops it or gives it another name."""
        columns = [self.column() for _ in range(self.one([1, 1, 2, 2, 3, 4, 6]))]
        # A name is what is there up to the first space outside of quotes.
        names = [re.match(r'\s*("(?:[^"]|"")*"|\'(?:[^\']|\'\')*\'|`(?:[^`]|``)*`|\[[^\]]*\]|[^\s/(,]+)', column) for column in columns]
        names = [name[1] if name else "a" for name in names]
        parts = columns + [self.table_constraint(names) for _ in range(self.one([0, 0, 0, 1, 1, 2]))]
        table = self.name()
        text = self.spaced("CREATE TABLE", self.one(["", "", "", "IF NOT EXISTS", "main."])) + table + self.one(["", " ", "\n"])
        between = self.one([", ", ",", " ,\n  ", ", /* , */ "])
        text += "(" + between.join(parts) + self.one(["", " ", "\n"]) + ")"
        text += self.one(["", "", "", "", " STRICT", " WITHOUT ROWID", " WITHOUT ROWID, STRICT", " strict , without rowid", " /* STRICT */", " -- STRICT"])
        for _ in range(self.one([0, 0, 1, 1, 2])):
            text += "\n;" + self.index(table, names)
        for _ in range(self.one([0, 0, 0, 1, 2])):
            text += "\n;" + self.one([
                lambda: f"ALTER TABLE {table} ADD COLUMN {self.column()}",
                lambda: f"ALTER TABLE {table} ADD COLUMN {self.name()} {self.one(TYPES)} DEFAULT {self.default()}",
                lambda: f"ALTER TABLE {table} RENAME COLUMN {self.one(names)} TO {self.name()}",
                lambda: f"ALTER TABLE {table} DROP COLUMN {self.one(names)}",
                lambda: f"ALTER TABLE {table} RENAME TO {self.name()}",
            ])()
        if self.maybe(0.15):  # Something is wrong in it, or just unusual.
            place = self.random.randrange(len(text))
            text = text[:place] + self.one(["", " ", self.one(PIECES), self.one(WORDS)]) + text[place + self.random.randint(0, 3):]
        return text

    def tokens(self):
        parts = []
        for _ in range(self.random.randint(1, 12)):
            parts.append(self.one(self.one([PIECES, PIECES, PIECES, WORDS, SPACES, ["{:c}".format(self.random.randint(1, 255))]])))
        return "".join(parts)


def suite(folder, what):
    """What stands in SQLite's test files. They are written in Tcl, but tokens can be found in any text."""
    for path in sorted(Path(folder).glob("*.test")):
        text = path.read_bytes().replace(b"\0", b"")
        if what == "tokens":
            yield from re.split(rb"\n(?=do_|#|\n)", text)
            continue
        for found in re.finditer(rb"create\s+(?:temp\s+|virtual\s+)?table\b", text, re.I):
            rest = text[found.start():found.start() + 4000]
            # The statement ends at a semicolon, or with what is around it in Tcl.
            for end in re.finditer(rb'[;"}\]]', rest):
                yield rest[:end.start()]
                if end[0] in b";" or end.start() > 1500:
                    break


def main():
    what = sys.argv[1]
    if what == "suite":
        folder, output, what = sys.argv[2:]
        texts = suite(folder, what)
    else:
        output, seed, count = sys.argv[2], sys.argv[3], int(sys.argv[4])
        maker = Maker(f"{what} {seed}")
        make = maker.tokens if what == "tokens" else maker.table
        texts = (make().encode("utf-8", "replace") for _ in range(count))
    with open(output, "wb") as file:
        for text in texts:
            if text:
                file.write(text + b"\0")


main()
