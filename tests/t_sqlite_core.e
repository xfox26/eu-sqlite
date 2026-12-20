-- Test suite: Core CRUD, disk WAL defaults, extensions (FTS5/JSONB/R-Tree/math/dbstat),
-- transactions with automatic rollback, prepared statements, and online backup.

include std/error.e
include std/filesys.e
include std/text.e
include std/try.e
include ext/sqlite/sqlite.e

integer g_pass = 0
integer g_fail = 0

procedure check(integer cond, sequence msg)
	if cond then
		g_pass += 1
	else
		g_fail += 1
		printf(2, "FAIL [core]: %s\n", {msg})
	end if
end procedure

procedure check_eq(object got, object expected, sequence msg)
	if equal(got, expected) then
		g_pass += 1
	else
		g_fail += 1
		printf(2, "FAIL [core]: %s\n  got:      %s\n  expected: %s\n", {
			msg, sprint(got), sprint(expected)
		})
	end if
end procedure

procedure cleanup_db(sequence base)
	integer _
	if file_exists(base) then _ = delete_file(base) end if
	if file_exists(base & "-wal") then _ = delete_file(base & "-wal") end if
	if file_exists(base & "-shm") then _ = delete_file(base & "-shm") end if
end procedure

function tx_insert_ok(atom db, integer v)
	if db_exec(db, "INSERT INTO tx_tbl (v) VALUES (?1)", {v}) != EUSQL_OK then
		crash(db_errmsg())
	end if
	return db_last_insert_rowid(db)
end function

function tx_insert_crash(atom db, integer v)
	if db_exec(db, "INSERT INTO tx_tbl (v) VALUES (?1)", {v}) != EUSQL_OK then
		crash(db_errmsg())
	end if
	crash("abort transaction")
	return 0
end function

-- 1. Engine version & basic in-memory CRUD
sequence ver = db_version()
check(length(ver) > 0 and match("3.", ver) = 1, "db_version starts with 3.")

atom db = db_open(":memory:")
check(db != 0, "db_open :memory:")
check_eq(db_exec(db, "CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT UNIQUE NOT NULL);"), EUSQL_OK, "create users")
check_eq(db_exec(db, "INSERT INTO users (name) VALUES (?1)", {"Alice"}), EUSQL_OK, "insert Alice")
check_eq(db_last_insert_rowid(db), 1, "last_insert_rowid == 1")
check_eq(db_changes(db), 1, "changes == 1")
check_eq(db_exec(db, "INSERT INTO users (name) VALUES (?1)", {"Bob"}), EUSQL_OK, "insert Bob")
check_eq(db_last_insert_rowid(db), 2, "last_insert_rowid == 2")

-- UNIQUE constraint error + db_errmsg()
check_eq(db_exec(db, "INSERT INTO users (name) VALUES (?1)", {"Alice"}), EUSQL_CONSTRAINT, "UNIQUE constraint code")
check(length(db_errmsg()) > 0, "UNIQUE constraint errmsg non-empty")

-- Queries
check_eq(db_query(db, "SELECT id, name FROM users ORDER BY id"), {{1, "Alice"}, {2, "Bob"}}, "db_query all rows")
check_eq(db_query_one(db, "SELECT name FROM users WHERE id = ?1", {2}), {"Bob"}, "db_query_one hit")
check_eq(db_query_one(db, "SELECT name FROM users WHERE id = ?1", {999}), {}, "db_query_one miss")
check_eq(db_scalar(db, "SELECT count(*) FROM users"), 2, "db_scalar count")
check(is_sql_null(db_scalar(db, "SELECT name FROM users WHERE id = 999")), "db_scalar miss default SQL_NULL")
check_eq(db_scalar(db, "SELECT name FROM users WHERE id = 999", {}, "missing"), "missing", "db_scalar custom default")

-- Error handling on invalid SQL
check(db_exec(db, "SELECT * FROM no_such_table_core;") != EUSQL_OK, "missing table exec error")
check(match("no_such_table_core", db_errmsg()) > 0, "errmsg mentions missing table")
check_eq(db_query(db, "SELECT * FROM no_such_table_core;"), -1, "db_query returns -1 on error")
check_eq(db_query_one(db, "SELECT * FROM no_such_table_core;"), -1, "db_query_one returns -1 on error")

-- 2. Default foreign_keys = ON
check_eq(db_scalar(db, "PRAGMA foreign_keys;"), 1, "default foreign_keys=ON")
check_eq(db_exec(db,
	"CREATE TABLE parent (id INTEGER PRIMARY KEY);" &
	"CREATE TABLE child (pid INTEGER REFERENCES parent(id));"
), EUSQL_OK, "create fk tables")
check_eq(db_exec(db, "INSERT INTO child (pid) VALUES (999);"), EUSQL_CONSTRAINT, "FK constraint enforced")

-- 3. Built-in extensions: FTS5, JSON/JSONB, math, R-Tree, dbstat
check_eq(db_exec(db, "CREATE VIRTUAL TABLE docs USING fts5(title, body);"), EUSQL_OK, "create fts5")
check_eq(db_exec(db, "INSERT INTO docs VALUES ('eu', 'threaded euphoria sqlite wal');"), EUSQL_OK, "insert fts5")
check_eq(db_scalar(db, "SELECT count(*) FROM docs WHERE docs MATCH 'sqlite';"), 1, "fts5 match")
check_eq(db_scalar(db, "SELECT json_extract(jsonb('{\"n\":77}'), '$.n');"), 77, "json/jsonb extract")
check_eq(db_scalar(db, "SELECT round(sqrt(144.0), 1);"), 12.0, "math sqrt")
check_eq(db_exec(db, "CREATE VIRTUAL TABLE spatial USING rtree(id, x0, x1, y0, y1);"), EUSQL_OK, "create rtree")
check_eq(db_exec(db, "INSERT INTO spatial VALUES (10, 0.0, 5.0, 0.0, 5.0);"), EUSQL_OK, "insert rtree")
check_eq(db_scalar(db, "SELECT id FROM spatial WHERE x1 >= 2 AND x0 <= 3;"), 10, "rtree query")
check(db_scalar(db, "SELECT count(*) FROM dbstat;") >= 1, "dbstat virtual table")

-- 4. db_transaction commit & automatic rollback via std/try.e
check_eq(db_exec(db, "CREATE TABLE tx_tbl (id INTEGER PRIMARY KEY, v INT);"), EUSQL_OK, "create tx_tbl")
sequence tr1 = db_transaction(db, routine_id("tx_insert_ok"), {11})
check_eq(tr1, {TRY_OK, 1}, "tx commit returns {TRY_OK, 1}")
sequence tr2 = db_transaction(db, routine_id("tx_insert_crash"), {22})
check_eq(tr2[1], TRY_ERROR, "tx crash rolls back with TRY_ERROR")
check_eq(db_scalar(db, "SELECT count(*) FROM tx_tbl;"), 1, "tx rollback left only 1 row")

-- Manual begin/commit/rollback
check_eq(db_begin(db), EUSQL_OK, "db_begin")
check_eq(db_exec(db, "INSERT INTO tx_tbl (v) VALUES (33);"), EUSQL_OK, "manual tx insert")
check_eq(db_rollback(db), EUSQL_OK, "db_rollback")
check_eq(db_scalar(db, "SELECT count(*) FROM tx_tbl;"), 1, "manual rollback reverted insert")
check_eq(db_begin(db), EUSQL_OK, "db_begin 2")
check_eq(db_exec(db, "INSERT INTO tx_tbl (v) VALUES (44);"), EUSQL_OK, "manual tx insert 2")
check_eq(db_commit(db), EUSQL_OK, "db_commit")
check_eq(db_scalar(db, "SELECT count(*) FROM tx_tbl;"), 2, "manual commit persisted insert")

-- 5. Layer 2 prepared statement reuse + stmt_columns + stmt_row_pairs + stmt_query_all
atom ins = stmt_prepare(db, "INSERT INTO tx_tbl (v) VALUES (?1);")
check(ins != 0, "stmt_prepare insert")
for i = 1 to 3 do
	check_eq(stmt_reset(ins), EUSQL_OK, "stmt_reset")
	check_eq(stmt_clear_bindings(ins), EUSQL_OK, "stmt_clear_bindings")
	check_eq(stmt_bind(ins, 1, i * 100), EUSQL_OK, "stmt_bind")
	check_eq(stmt_step(ins), EUSQL_DONE, "stmt_step done")
end for
check_eq(stmt_finalize(ins), EUSQL_OK, "stmt_finalize insert")

atom sel = stmt_prepare(db, "SELECT id, v FROM tx_tbl ORDER BY id LIMIT 2;")
check_eq(stmt_col_count(sel), 2, "stmt_col_count")
check_eq(stmt_columns(sel), {"id", "v"}, "stmt_columns")
check_eq(stmt_step(sel), EUSQL_ROW, "stmt_step row")
check_eq(stmt_row_pairs(sel), {{"id", 1}, {"v", 11}}, "stmt_row_pairs")
check_eq(stmt_reset(sel), EUSQL_OK, "stmt_reset sel")
check_eq(stmt_query_all(sel), {{1, 11}, {2, 44}}, "stmt_query_all")
check_eq(stmt_finalize(sel), EUSQL_OK, "stmt_finalize sel")

-- 6. In-memory handle-to-handle backup
atom bk_mem = db_open(":memory:")
check_eq(db_backup_db(db, db), EUSQL_MISUSE, "backup_db rejects same handle")
check_eq(db_backup_db(db, bk_mem), EUSQL_OK, "backup_db :memory: -> :memory:")
check_eq(db_scalar(bk_mem, "SELECT count(*) FROM tx_tbl;"), 5, "backup_db row count")
check_eq(db_close(bk_mem), EUSQL_OK, "close bk_mem")
check_eq(db_close(db), EUSQL_OK, "close :memory:")

-- 7. On-disk WAL defaults + opt-out + online file backup
sequence dpath = "t_core_wal.db"
sequence bpath = "t_core_backup.db"
cleanup_db(dpath)
cleanup_db(bpath)

atom disk = db_open(dpath)
check(disk != 0, "db_open disk")
check_eq(db_scalar(disk, "PRAGMA journal_mode;"), "wal", "disk default WAL enabled")
check_eq(db_scalar(disk, "PRAGMA foreign_keys;"), 1, "disk default foreign_keys=ON")
check_eq(db_busy_timeout(disk, 2500), EUSQL_OK, "db_busy_timeout")
check_eq(db_exec(disk, "CREATE TABLE kv (k TEXT PRIMARY KEY, v TEXT);"), EUSQL_OK, "disk create kv")
check_eq(db_exec(disk, "INSERT INTO kv VALUES (?1, ?2);", {"hello", "wal"}), EUSQL_OK, "disk insert kv")
check_eq(db_backup(disk, bpath), EUSQL_OK, "online db_backup to file")
check_eq(db_close(disk), EUSQL_OK, "close disk")

atom bk_disk = db_open(bpath, {{"readonly", 1}, {"wal", 0}})
check(bk_disk != 0, "open backup readonly")
check_eq(db_scalar(bk_disk, "SELECT v FROM kv WHERE k = ?1;", {"hello"}), "wal", "backup value preserved")
check_eq(db_close(bk_disk), EUSQL_OK, "close backup")

-- Opt out of WAL and foreign_keys
sequence no_wal = "t_core_nowal.db"
cleanup_db(no_wal)
atom d2 = db_open(no_wal, {{"wal", 0}, {"foreign_keys", 0}})
check(d2 != 0, "db_open wal=0 fk=0")
check(not equal(db_scalar(d2, "PRAGMA journal_mode;"), "wal"), "WAL opt-out respected")
check_eq(db_scalar(d2, "PRAGMA foreign_keys;"), 0, "foreign_keys opt-out respected")
check_eq(db_close(d2), EUSQL_OK, "close d2")

cleanup_db(dpath)
cleanup_db(bpath)
cleanup_db(no_wal)

printf(1, "t_sqlite_core: %d passed, %d failed\n", {g_pass, g_fail})
if g_fail > 0 then
	abort(1)
end if
