-- Test suite: Type round-tripping (int64, double, UTF-8/emojis, BLOB with 0x00,
-- empty text/blob vs SQL_NULL, and is_sql_null / is_sql_blob predicates).

include std/text.e
include ext/sqlite/sqlite.e

integer g_pass = 0
integer g_fail = 0

procedure check(integer cond, sequence msg)
	if cond then
		g_pass += 1
	else
		g_fail += 1
		printf(2, "FAIL [types]: %s\n", {msg})
	end if
end procedure

procedure check_eq(object got, object expected, sequence msg)
	if equal(got, expected) then
		g_pass += 1
	else
		g_fail += 1
		printf(2, "FAIL [types]: %s\n  got:      %s\n  expected: %s\n", {
			msg, sprint(got), sprint(expected)
		})
	end if
end procedure

-- 1. Predicate edge cases (must never confuse NULL with 0, "", {}, or strings)
check_eq(is_sql_null(SQL_NULL), 1, "is_sql_null(SQL_NULL)")
check_eq(is_sql_null(0), 0, "is_sql_null(0)")
check_eq(is_sql_null(0.0), 0, "is_sql_null(0.0)")
check_eq(is_sql_null(""), 0, "is_sql_null(\"\")")
check_eq(is_sql_null({}), 0, "is_sql_null({})")
check_eq(is_sql_null("null"), 0, "is_sql_null(\"null\")")
check_eq(is_sql_null(sql_blob({})), 0, "is_sql_null(empty blob)")

check_eq(is_sql_blob(sql_blob({1, 2})), 1, "is_sql_blob(blob)")
check_eq(is_sql_blob(sql_blob({})), 1, "is_sql_blob(empty blob)")
check_eq(is_sql_blob({1, 2}), 0, "is_sql_blob(raw seq)")
check_eq(is_sql_blob("hello"), 0, "is_sql_blob(string)")
check_eq(is_sql_blob(0), 0, "is_sql_blob(atom)")
check_eq(blob_bytes(sql_blob({0, 255})), {0, 255}, "blob_bytes unwraps")
check_eq(blob_bytes({5, 6}), {5, 6}, "blob_bytes passthrough")

atom db = db_open(":memory:")
check(db != 0, "db_open :memory:")
check_eq(db_exec(db,
	"CREATE TABLE types_t (" &
	"  id INTEGER PRIMARY KEY," &
	"  i INT," &
	"  r REAL," &
	"  t TEXT," &
	"  b BLOB," &
	"  n TEXT" &
	");"
), EUSQL_OK, "create types_t")

-- 2. Integers including >32-bit and 2^53+1 on 64-bit
atom big_pos = 9007199254740993  -- 2^53 + 1
atom big_neg = -9007199254740993
ifdef BITS64 then
	check_eq(db_exec(db, "INSERT INTO types_t (i, r, t, b, n) VALUES (?1, ?2, ?3, ?4, ?5)", {
		big_pos, 3.141592653589793, "ola mundo \xF0\x9F\x9A\x80", sql_blob({0, 1, 127, 0, 255, 66}), SQL_NULL
	}), EUSQL_OK, "insert row 1 (64-bit)")
	check_eq(db_exec(db, "INSERT INTO types_t (i, r, t, b, n) VALUES (?1, ?2, ?3, ?4, ?5)", {
		big_neg, -2.5, "caf\xC3\xA9 \xE2\x9C\x93 \xF0\x9F\x8C\x8D", sql_blob({0, 0, 0}), ""
	}), EUSQL_OK, "insert row 2 (64-bit)")
elsedef
	check_eq(db_exec(db, "INSERT INTO types_t (i, r, t, b, n) VALUES (?1, ?2, ?3, ?4, ?5)", {
		5000000000, 3.141592653589793, "ola mundo \xF0\x9F\x9A\x80", sql_blob({0, 1, 127, 0, 255, 66}), SQL_NULL
	}), EUSQL_OK, "insert row 1 (32-bit)")
	check_eq(db_exec(db, "INSERT INTO types_t (i, r, t, b, n) VALUES (?1, ?2, ?3, ?4, ?5)", {
		-5000000000, -2.5, "caf\xC3\xA9 \xE2\x9C\x93 \xF0\x9F\x8C\x8D", sql_blob({0, 0, 0}), ""
	}), EUSQL_OK, "insert row 2 (32-bit)")
end ifdef

-- Row 3: empty string and empty blob vs SQL_NULL
check_eq(db_exec(db, "INSERT INTO types_t (i, r, t, b, n) VALUES (?1, ?2, ?3, ?4, ?5)", {
	0, 0.0, "", sql_blob({}), SQL_NULL
}), EUSQL_OK, "insert row 3 (empty vs NULL)")

-- Row 4: all 256 byte values 0..255 in a BLOB
sequence all_bytes = repeat(0, 256)
for i = 0 to 255 do
	all_bytes[i + 1] = i
end for
check_eq(db_exec(db, "INSERT INTO types_t (i, r, t, b, n) VALUES (?1, ?2, ?3, ?4, ?5)", {
	42, 1.25, "bytes", sql_blob(all_bytes), "ok"
}), EUSQL_OK, "insert row 4 (all 256 byte values)")

sequence rows = db_query(db, "SELECT i, r, t, b, n FROM types_t ORDER BY id")
check_eq(length(rows), 4, "4 rows fetched")

ifdef BITS64 then
	check_eq(rows[1][1], big_pos, "row 1 int64 2^53+1")
	check_eq(rows[2][1], big_neg, "row 2 int64 -(2^53+1)")
elsedef
	check_eq(rows[1][1], 5000000000, "row 1 64-bit atom > 2^32")
	check_eq(rows[2][1], -5000000000, "row 2 negative 64-bit atom")
end ifdef

check(rows[1][2] > 3.141592653589 and rows[1][2] < 3.141592653590, "row 1 double precision")
check_eq(rows[1][3], "ola mundo \xF0\x9F\x9A\x80", "row 1 UTF-8 + rocket emoji")
check_eq(is_sql_blob(rows[1][4]), 1, "row 1 blob tagged")
check_eq(blob_bytes(rows[1][4]), {0, 1, 127, 0, 255, 66}, "row 1 blob with embedded NUL")
check_eq(is_sql_null(rows[1][5]), 1, "row 1 SQL_NULL preserved")

check_eq(rows[2][2], -2.5, "row 2 negative float")
check_eq(rows[2][3], "caf\xC3\xA9 \xE2\x9C\x93 \xF0\x9F\x8C\x8D", "row 2 accents + check + globe emoji")
check_eq(blob_bytes(rows[2][4]), {0, 0, 0}, "row 2 all-NUL blob")
check_eq(rows[2][5], "", "row 2 empty string not NULL")
check_eq(is_sql_null(rows[2][5]), 0, "row 2 empty string fails is_sql_null")

check_eq(rows[3][1], 0, "row 3 integer 0")
check_eq(rows[3][2], 0.0, "row 3 float 0.0")
check_eq(rows[3][3], "", "row 3 empty text")
check_eq(is_sql_blob(rows[3][4]), 1, "row 3 empty blob tagged")
check_eq(blob_bytes(rows[3][4]), {}, "row 3 empty blob length 0")
check_eq(is_sql_null(rows[3][5]), 1, "row 3 NULL")

check_eq(blob_bytes(rows[4][4]), all_bytes, "row 4 full 0..255 BLOB round-trip")

-- 3. stmt_bind_all + clear_bindings sets omitted params to SQL_NULL
atom st = stmt_prepare(db, "INSERT INTO types_t (i, r, t, b, n) VALUES (?1, ?2, ?3, ?4, ?5)")
check_eq(stmt_bind_all(st, {123, 4.5, "abc", sql_blob({9, 0, 8}), "z"}), EUSQL_OK, "stmt_bind_all")
check_eq(stmt_step(st), EUSQL_DONE, "stmt_step row 5")
check_eq(stmt_reset(st), EUSQL_OK, "stmt_reset")
check_eq(stmt_clear_bindings(st), EUSQL_OK, "stmt_clear_bindings")
check_eq(stmt_bind(st, 1, 124), EUSQL_OK, "stmt_bind col 1 only")
check_eq(stmt_step(st), EUSQL_DONE, "stmt_step row 6")
check_eq(stmt_finalize(st), EUSQL_OK, "stmt_finalize")

sequence r6 = db_query_one(db, "SELECT i, r, t, b, n FROM types_t WHERE id = 6")
check_eq(r6[1], 124, "row 6 bound int")
check_eq(is_sql_null(r6[2]), 1, "row 6 cleared col 2 is NULL")
check_eq(is_sql_null(r6[3]), 1, "row 6 cleared col 3 is NULL")
check_eq(is_sql_null(r6[4]), 1, "row 6 cleared col 4 is NULL")
check_eq(is_sql_null(r6[5]), 1, "row 6 cleared col 5 is NULL")

check_eq(db_close(db), EUSQL_OK, "db_close")

printf(1, "t_sqlite_types: %d passed, %d failed\n", {g_pass, g_fail})
if g_fail > 0 then
	abort(1)
end if
