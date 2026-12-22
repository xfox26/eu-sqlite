--**
-- **Layer 1 — Simple API ("Euphoria style")** for `eu-sqlite` (`namespace sqlite`).
--
-- Recommended entry point for everyday database usage: `include ext/sqlite/sqlite.e`.
-- Opens on-disk databases with sensible defaults (`WAL`, `busy_timeout=5000`, `foreign_keys=ON`),
-- exposes zero C structs or raw pointers, and automatically re-exports
-- `ext/sqlite/stmt.e` (Layer 2 prepared statements & `SQL_NULL`/`sql_blob`) and
-- `ext/sqlite/loader.e` (`EUSQL_*` status/type/open constants).
--
-- For multithreaded writes and parallel WAL reads, also import `ext/sqlite/sqlite_threaded.e`.

namespace sqlite

include std/machine.e
include std/try.e
public include ext/sqlite/loader.e
public include ext/sqlite/stmt.e

function opt_get(sequence opts, sequence key, object default_val)
	for i = 1 to length(opts) do
		object kv = opts[i]
		if sequence(kv) and length(kv) >= 2 and sequence(kv[1]) and equal(kv[1], key) then
			return kv[2]
		end if
	end for
	return default_val
end function

--**
-- Return the embedded SQLite engine version string (e.g., `"3.55.0"`).
--
-- Returns:
-- UTF-8 version string.
public function db_version()
	atom p = c_func(C_EUSQL_VERSION, {})
	if p = 0 then
		return ""
	end if
	return peek_string(p)
end function

--**
-- Return the SQLite error code captured on the current OS thread by the most recent call.
--
-- Returns:
-- Integer error code (`EUSQL_OK`, `EUSQL_ERROR`, `EUSQL_BUSY`, `EUSQL_CONSTRAINT`, etc.).
public function db_errcode()
	return c_func(C_EUSQL_ERRCODE, {})
end function

--**
-- Return the SQLite error message captured on the current OS thread by the most recent call.
-- Backed by a `_Thread_local` buffer in the C shim (`[RISK-042]`).
--
-- Returns:
-- UTF-8 error message string, or `""` when the last call succeeded.
public function db_errmsg()
	atom p = c_func(C_EUSQL_ERRMSG, {})
	if p = 0 then
		return ""
	end if
	return peek_string(p)
end function

--**
-- Open an embedded SQLite database (`":memory:"` or a filesystem path).
-- For writable on-disk databases, applies `PRAGMA journal_mode=WAL`,
-- `PRAGMA busy_timeout=5000`, and `PRAGMA foreign_keys=ON` automatically unless disabled in `opts`.
--
-- Parameters:
-- - `path`: filesystem path or `":memory:"`.
-- - `opts`: optional sequence of `{key, value}` pairs:
--   - `{"wal", 0|1}` (default `1` for writable on-disk databases)
--   - `{"busy_timeout", ms}` (default `5000`)
--   - `{"foreign_keys", 0|1}` (default `1`)
--   - `{"readonly", 0|1}` (default `0`)
--   - `{"create", 0|1}` (default `1`)
--   - `{"uri", 0|1}` (default `0`)
--   - `{"flags", raw_flags}` (optional raw `EUSQL_OPEN_*` bitmask override)
--
-- Returns:
-- Non-zero database handle on success, or `0` on failure (check `db_errmsg()`).
--
-- Example:
-- ```euphoria
-- include ext/sqlite/sqlite.e
-- atom db = db_open(":memory:")
-- db_exec(db, "CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)")
-- db_exec(db, "INSERT INTO users (name) VALUES (?1)", {"Alice"})
-- sequence rows = db_query(db, "SELECT id, name FROM users")
-- db_close(db)
-- ```
public function db_open(sequence path, sequence opts = {})
	integer readonly = opt_get(opts, "readonly", 0)
	integer create = opt_get(opts, "create", 1)
	integer use_uri = opt_get(opts, "uri", 0)
	integer wal = opt_get(opts, "wal", 1)
	integer busy_ms = opt_get(opts, "busy_timeout", 5000)
	integer fk = opt_get(opts, "foreign_keys", 1)

	integer flags = opt_get(opts, "flags", 0)
	if flags = 0 then
		if readonly then
			flags = EUSQL_OPEN_READONLY
		else
			flags = EUSQL_OPEN_READWRITE
			if create then
				flags = or_bits(flags, EUSQL_OPEN_CREATE)
			end if
		end if
		if use_uri then
			flags = or_bits(flags, EUSQL_OPEN_URI)
		end if
	end if

	atom p_path = allocate_string(path)
	atom db = c_func(C_EUSQL_OPEN, {p_path, flags})
	free(p_path)
	if db = 0 then
		return 0
	end if

	if busy_ms > 0 then
		integer _ = c_func(C_EUSQL_BUSY_TIMEOUT, {db, busy_ms})
	end if

	if readonly = 0 then
		if fk then
			integer _ = db_exec(db, "PRAGMA foreign_keys=ON;")
		else
			integer _ = db_exec(db, "PRAGMA foreign_keys=OFF;")
		end if
		integer is_mem = equal(path, ":memory:") or (length(path) = 0)
		if wal and is_mem = 0 then
			integer _ = db_exec(db, "PRAGMA journal_mode=WAL;")
		end if
	end if

	return db
end function

--**
-- Close a database handle and release its SQLite resources.
-- Safe to call with `0`.
--
-- Parameters:
-- - `db`: database handle returned by `db_open()`.
--
-- Returns:
-- `EUSQL_OK` (`0`) on success, or a SQLite error code (e.g. `EUSQL_BUSY` if statements remain unfinalized).
public function db_close(atom db)
	if db = 0 then
		return EUSQL_OK
	end if
	return c_func(C_EUSQL_CLOSE, {db})
end function

--**
-- Return the rowid of the most recent successful `INSERT` on `db`.
--
-- Parameters:
-- - `db`: database handle.
--
-- Returns:
-- 64-bit signed rowid (`0` if none or invalid handle).
public function db_last_insert_rowid(atom db)
	return c_func(C_EUSQL_LAST_INSERT_ROWID, {db})
end function

--**
-- Return the number of rows inserted, updated, or deleted by the most recent statement on `db`.
--
-- Parameters:
-- - `db`: database handle.
--
-- Returns:
-- Integer row count.
public function db_changes(atom db)
	return c_func(C_EUSQL_CHANGES, {db})
end function

--**
-- Set the busy retry timeout (in milliseconds) for lock contention on `db`.
--
-- Parameters:
-- - `db`: database handle.
-- - `ms`: timeout in milliseconds (`0` disables waiting).
--
-- Returns:
-- `EUSQL_OK` (`0`) on success, or a SQLite error code.
public function db_busy_timeout(atom db, integer ms)
	return c_func(C_EUSQL_BUSY_TIMEOUT, {db, ms})
end function

--**
-- Cancel any pending SQLite operation executing on `db` (safe to call from another OS thread).
-- The interrupted call returns `EUSQL_INTERRUPT`.
--
-- Parameters:
-- - `db`: database handle.
public procedure db_interrupt(atom db)
	c_proc(C_EUSQL_INTERRUPT, {db})
end procedure

--**
-- Perform an online backup of `src_db` to the database file at `dest_path`
-- using SQLite's incremental `sqlite3_backup_*` API (safe while WAL readers/writers are active).
--
-- Parameters:
-- - `src_db`: open source database handle.
-- - `dest_path`: destination database file path (created if missing).
--
-- Returns:
-- `EUSQL_OK` (`0`) on success, or a SQLite error code.
public function db_backup(atom src_db, sequence dest_path)
	atom p_dest = allocate_string(dest_path)
	integer rc = c_func(C_EUSQL_BACKUP, {src_db, p_dest})
	free(p_dest)
	return rc
end function

--**
-- Perform an online backup from one open database handle to another (including `:memory:`).
--
-- Parameters:
-- - `src_db`: open source database handle.
-- - `dest_db`: open destination database handle (must differ from `src_db`).
--
-- Returns:
-- `EUSQL_OK` (`0`) on success, or a SQLite error code.
public function db_backup_db(atom src_db, atom dest_db)
	return c_func(C_EUSQL_BACKUP_DB, {src_db, dest_db})
end function

--**
-- Execute a SQL statement (supports multi-statement scripts when `params` is empty,
-- or parameterized single statements when `params` is non-empty).
--
-- Parameters:
-- - `db`: database handle.
-- - `sql`: UTF-8 SQL string.
-- - `params`: optional positional parameter sequence (default `{}`).
--
-- Returns:
-- `EUSQL_OK` (`0`) on success, or a SQLite error code (inspect `db_errmsg()`).
public function db_exec(atom db, sequence sql, sequence params = {})
	if length(params) = 0 then
		atom p_sql = allocate_string(sql)
		integer rc = c_func(C_EUSQL_EXEC, {db, p_sql})
		free(p_sql)
		return rc
	end if

	atom st = stmt_prepare(db, sql)
	if st = 0 then
		return db_errcode()
	end if

	integer rc = stmt_bind_all(st, params)
	if rc = EUSQL_OK then
		rc = stmt_step(st)
		while rc = EUSQL_ROW do
			rc = stmt_step(st)
		end while
		if rc = EUSQL_DONE then
			rc = EUSQL_OK
		end if
	end if

	integer _ = stmt_finalize(st)
	return rc
end function

--**
-- Execute a query and return all result rows as a sequence of row sequences.
--
-- Parameters:
-- - `db`: database handle.
-- - `sql`: UTF-8 SQL query.
-- - `params`: optional positional parameter sequence (default `{}`).
--
-- Returns:
-- Sequence of rows on success (empty `{}` when no rows match), or `-1` on error (check `db_errmsg()`).
public function db_query(atom db, sequence sql, sequence params = {})
	atom st = stmt_prepare(db, sql)
	if st = 0 then
		return -1
	end if

	integer rc = stmt_bind_all(st, params)
	if rc != EUSQL_OK then
		integer _ = stmt_finalize(st)
		return -1
	end if

	object rows = stmt_query_all(st)
	integer fin_rc = stmt_finalize(st)
	if atom(rows) then
		return -1
	end if
	if fin_rc != EUSQL_OK then
		return -1
	end if
	return rows
end function

--**
-- Execute a query and return the first row, or `{}` if no rows matched (`-1` on error).
--
-- Parameters:
-- - `db`: database handle.
-- - `sql`: UTF-8 SQL query.
-- - `params`: optional positional parameter sequence (default `{}`).
--
-- Returns:
-- First row sequence, `{}` if empty, or `-1` on error (check `db_errmsg()`).
public function db_query_one(atom db, sequence sql, sequence params = {})
	atom st = stmt_prepare(db, sql)
	if st = 0 then
		return -1
	end if

	integer rc = stmt_bind_all(st, params)
	if rc != EUSQL_OK then
		integer _ = stmt_finalize(st)
		return -1
	end if

	rc = stmt_step(st)
	object res
	if rc = EUSQL_ROW then
		res = stmt_row(st)
	elsif rc = EUSQL_DONE then
		res = {}
	else
		res = -1
	end if

	integer _ = stmt_finalize(st)
	return res
end function

--**
-- Execute a query and return the first column of the first row.
--
-- Parameters:
-- - `db`: database handle.
-- - `sql`: UTF-8 SQL query.
-- - `params`: optional positional parameter sequence (default `{}`).
-- - `default_val`: returned when no rows match or on error (default `SQL_NULL`).
--
-- Returns:
-- Scalar column value (`integer`/`atom`, string, `sql_blob`, or `SQL_NULL`), or `default_val`.
public function db_scalar(atom db, sequence sql, sequence params = {}, object default_val = SQL_NULL)
	object row = db_query_one(db, sql, params)
	if atom(row) or length(row) = 0 then
		return default_val
	end if
	return row[1]
end function

--**
-- Begin a database transaction.
--
-- Parameters:
-- - `db`: database handle.
-- - `mode`: transaction mode (`"DEFERRED"`, `"IMMEDIATE"`, or `"EXCLUSIVE"`; default `"IMMEDIATE"`).
--
-- Returns:
-- `EUSQL_OK` (`0`) on success, or a SQLite error code.
public function db_begin(atom db, sequence mode = "IMMEDIATE")
	return db_exec(db, "BEGIN " & mode & ";")
end function

--**
-- Commit the active database transaction.
--
-- Parameters:
-- - `db`: database handle.
--
-- Returns:
-- `EUSQL_OK` (`0`) on success, or a SQLite error code.
public function db_commit(atom db)
	return db_exec(db, "COMMIT;")
end function

--**
-- Roll back the active database transaction.
--
-- Parameters:
-- - `db`: database handle.
--
-- Returns:
-- `EUSQL_OK` (`0`) on success, or a SQLite error code.
public function db_rollback(atom db)
	return db_exec(db, "ROLLBACK;")
end function

--**
-- Run function `rid` inside a transaction with automatic rollback on failure or crash.
-- Uses `std/try.e` (`try_call`) so runtime errors or `crash()` roll back cleanly without
-- terminating the caller process. `rid` is called as `func(atom db, ...)`.
--
-- Parameters:
-- - `db`: database handle.
-- - `rid`: `routine_id` of a Euphoria function taking `db` followed by `args`.
-- - `args`: optional extra argument sequence (default `{}`).
-- - `mode`: transaction mode (`"IMMEDIATE"`, `"DEFERRED"`, or `"EXCLUSIVE"`).
--
-- Returns:
-- A 2-element sequence `{TRY_OK, return_value}` if committed,
-- or `{TRY_ERROR, error_message}` if rolled back.
--
-- Example:
-- ```euphoria
-- function transfer(atom db, integer src, integer dst, integer amount)
--     if db_exec(db, "UPDATE acct SET bal = bal - ?1 WHERE id = ?2", {amount, src}) != EUSQL_OK then
--         crash(db_errmsg())
--     end if
--     return db_exec(db, "UPDATE acct SET bal = bal + ?1 WHERE id = ?2", {amount, dst})
-- end function
--
-- sequence r = db_transaction(db, routine_id("transfer"), {1, 2, 50})
-- ```
public function db_transaction(atom db, integer rid, sequence args = {}, sequence mode = "IMMEDIATE")
	integer rc = db_begin(db, mode)
	if rc != EUSQL_OK then
		return {TRY_ERROR, db_errmsg()}
	end if

	sequence res = try_call(rid, {db} & args)
	if res[1] = TRY_OK then
		integer commit_rc = db_commit(db)
		if commit_rc != EUSQL_OK then
			sequence msg = db_errmsg()
			integer _ = db_rollback(db)
			return {TRY_ERROR, msg}
		end if
		return res
	else
		integer _ = db_rollback(db)
		return res
	end if
end function
