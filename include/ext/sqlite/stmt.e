--**
-- **Layer 2 — Complete API (Prepared Statements & Value Sentinels)** (`namespace sqlite_stmt`).
--
-- Provides full control over reusable compiled SQL statements (`stmt_prepare`, `stmt_bind`,
-- `stmt_step`, `stmt_reset`, `stmt_clear_bindings`, `stmt_columns`, `stmt_row_pairs`,
-- `stmt_finalize`) plus explicit type wrappers (`SQL_NULL` / `is_sql_null`,
-- `sql_blob` / `is_sql_blob` / `blob_bytes`). Automatically re-exported by `ext/sqlite/sqlite.e`.
--
-- **Thread-safety note:** do not share a single `stmt` handle across OS threads.

namespace sqlite_stmt

include std/machine.e
include ext/sqlite/loader.e

public constant
	-- Sentinel value representing SQL `NULL` (distinguishable from `0` and `""`).
	SQL_NULL = {"__EUSQL_NULL__"},
	-- Internal tag identifying a wrapped binary BLOB value returned by `sql_blob()`.
	SQL_BLOB_TAG = "__EUSQL_BLOB__"

-- Exact signed 64-bit bounds for safe `atom` -> `int64_t` detection on 32-bit/64-bit.
constant
	INT64_MIN_F = -9223372036854775808.0,
	INT64_MAX_PLUS1_F = 9223372036854775808.0

--**
-- Return `1` if `x` is the `SQL_NULL` sentinel, `0` otherwise.
--
-- Parameters:
-- - `x`: any Euphoria object.
--
-- Returns:
-- `1` when `x` equals `SQL_NULL`, `0` otherwise.
--
-- Example:
-- ```euphoria
-- if is_sql_null(row[2]) then
--     puts(1, "value is NULL\n")
-- end if
-- ```
public function is_sql_null(object x)
	if sequence(x) and length(x) = 1 and sequence(x[1]) and equal(x[1], "__EUSQL_NULL__") then
		return 1
	end if
	return 0
end function

--**
-- Wrap a raw byte sequence so `stmt_bind()` and `db_exec()`/`db_query()` bind it as SQL `BLOB`.
--
-- Parameters:
-- - `bytes`: sequence of byte integers (`0..255`), may contain embedded `0` bytes.
--
-- Returns:
-- A tagged BLOB sequence `{SQL_BLOB_TAG, bytes}` safe to pass across threads.
--
-- Example:
-- ```euphoria
-- db_exec(db, "INSERT INTO files (data) VALUES (?1)", {sql_blob({0, 1, 255, 0})})
-- ```
public function sql_blob(sequence bytes)
	return {SQL_BLOB_TAG, bytes}
end function

--**
-- Return `1` if `x` is a BLOB wrapper created by `sql_blob()` or returned from a `BLOB` column.
--
-- Parameters:
-- - `x`: any Euphoria object.
--
-- Returns:
-- `1` if `x` is a tagged BLOB, `0` otherwise.
public function is_sql_blob(object x)
	if sequence(x) and length(x) = 2 and sequence(x[1]) and equal(x[1], SQL_BLOB_TAG) and sequence(x[2]) then
		return 1
	end if
	return 0
end function

--**
-- Extract the raw byte sequence from a tagged BLOB wrapper (or return `bytes` as-is if already raw).
--
-- Parameters:
-- - `x`: a tagged BLOB returned by `sql_blob()` or a `BLOB` column query result.
--
-- Returns:
-- The underlying sequence of byte integers.
public function blob_bytes(sequence x)
	if is_sql_blob(x) then
		return x[2]
	end if
	return x
end function

--**
-- Return the SQLite error code captured on the current OS thread by the most recent call.
--
-- Returns:
-- Integer error code (`EUSQL_OK`, `EUSQL_ERROR`, `EUSQL_BUSY`, `EUSQL_CONSTRAINT`, etc.).
public function stmt_errcode()
	return c_func(C_EUSQL_ERRCODE, {})
end function

--**
-- Return the SQLite error message captured on the current OS thread by the most recent call.
-- Backed by a `_Thread_local` buffer in the C shim (`[RISK-042]`).
--
-- Returns:
-- UTF-8 string describing the last error, or `""` when the last call succeeded.
public function stmt_errmsg()
	atom p = c_func(C_EUSQL_ERRMSG, {})
	if p = 0 then
		return ""
	end if
	return peek_string(p)
end function

--**
-- Compile a SQL statement into a reusable prepared statement handle.
--
-- Parameters:
-- - `db`: database handle returned by `db_open()`.
-- - `sql`: UTF-8 SQL statement text.
--
-- Returns:
-- Non-zero statement handle on success, or `0` on failure (check `stmt_errmsg()`).
--
-- Example:
-- ```euphoria
-- atom st = stmt_prepare(db, "INSERT INTO users (name) VALUES (?1)")
-- ```
public function stmt_prepare(atom db, sequence sql)
	integer n = length(sql)
	atom p_sql = allocate_string(sql)
	atom st = c_func(C_EUSQL_PREPARE, {db, p_sql, n})
	free(p_sql)
	return st
end function

--**
-- Bind a single parameter at 1-based position `index` using smart type mapping:
-- - `SQL_NULL` -> SQL `NULL`
-- - `sql_blob(bytes)` -> SQL `BLOB` (handles embedded `0` bytes and empty blobs)
-- - `integer` or exact 64-bit integral `atom` -> SQL `INTEGER` (`int64_t`)
-- - fractional / out-of-range `atom` -> SQL `REAL` (`double`)
-- - `sequence` -> SQL `TEXT` (UTF-8 bytes)
--
-- Parameters:
-- - `stmt`: prepared statement handle.
-- - `index`: 1-based parameter position.
-- - `val`: Euphoria value to bind.
--
-- Returns:
-- `EUSQL_OK` (`0`) on success, or a SQLite error code on failure.
public function stmt_bind(atom stmt, integer index, object val)
	if is_sql_null(val) then
		return c_func(C_EUSQL_BIND_NULL, {stmt, index})
	elsif is_sql_blob(val) then
		sequence bytes = val[2]
		integer n = length(bytes)
		if n = 0 then
			return c_func(C_EUSQL_BIND_BLOB, {stmt, index, 0, 0})
		end if
		atom buf = allocate(n)
		poke(buf, bytes)
		integer rc = c_func(C_EUSQL_BIND_BLOB, {stmt, index, buf, n})
		free(buf)
		return rc
	elsif integer(val) then
		return c_func(C_EUSQL_BIND_INT64, {stmt, index, val})
	elsif atom(val) then
		if floor(val) = val and val >= INT64_MIN_F and val < INT64_MAX_PLUS1_F then
			return c_func(C_EUSQL_BIND_INT64, {stmt, index, val})
		end if
		return c_func(C_EUSQL_BIND_DOUBLE, {stmt, index, val})
	else
		integer n = length(val)
		if n = 0 then
			return c_func(C_EUSQL_BIND_TEXT, {stmt, index, 0, 0})
		end if
		atom buf = allocate(n)
		poke(buf, val)
		integer rc = c_func(C_EUSQL_BIND_TEXT, {stmt, index, buf, n})
		free(buf)
		return rc
	end if
end function

--**
-- Bind a sequence of positional parameters (`params[1]` -> `?1`, `params[2]` -> `?2`, ...).
--
-- Parameters:
-- - `stmt`: prepared statement handle.
-- - `params`: sequence of Euphoria values.
--
-- Returns:
-- `EUSQL_OK` (`0`) on success, or the first SQLite error code encountered.
public function stmt_bind_all(atom stmt, sequence params)
	for i = 1 to length(params) do
		integer rc = stmt_bind(stmt, i, params[i])
		if rc != EUSQL_OK then
			return rc
		end if
	end for
	return EUSQL_OK
end function

--**
-- Advance a prepared statement by one step.
--
-- Parameters:
-- - `stmt`: prepared statement handle.
--
-- Returns:
-- `EUSQL_ROW` (`100`) if a row is available, `EUSQL_DONE` (`101`) when finished,
-- `EUSQL_INTERRUPT` (`9`) if cancelled, or a SQLite error code.
public function stmt_step(atom stmt)
	return c_func(C_EUSQL_STEP, {stmt})
end function

--**
-- Reset a prepared statement so it can be executed again (keeps existing bindings).
--
-- Parameters:
-- - `stmt`: prepared statement handle.
--
-- Returns:
-- `EUSQL_OK` (`0`) on success, or a SQLite error code.
public function stmt_reset(atom stmt)
	return c_func(C_EUSQL_RESET, {stmt})
end function

--**
-- Reset all bound parameters of a prepared statement back to SQL `NULL`.
--
-- Parameters:
-- - `stmt`: prepared statement handle.
--
-- Returns:
-- `EUSQL_OK` (`0`) on success, or a SQLite error code.
public function stmt_clear_bindings(atom stmt)
	return c_func(C_EUSQL_CLEAR_BINDINGS, {stmt})
end function

--**
-- Return the number of result columns in a prepared statement.
--
-- Parameters:
-- - `stmt`: prepared statement handle.
--
-- Returns:
-- Column count (`0` for non-query statements or invalid handle).
public function stmt_col_count(atom stmt)
	return c_func(C_EUSQL_COL_COUNT, {stmt})
end function

--**
-- Return the column names of a prepared statement as a sequence of strings.
--
-- Parameters:
-- - `stmt`: prepared statement handle.
--
-- Returns:
-- Sequence of column name strings in result order.
public function stmt_columns(atom stmt)
	integer ncols = c_func(C_EUSQL_COL_COUNT, {stmt})
	sequence cols = repeat("", ncols)
	for i = 0 to ncols - 1 do
		atom p = c_func(C_EUSQL_COL_NAME, {stmt, i})
		if p != 0 then
			cols[i + 1] = peek_string(p)
		end if
	end for
	return cols
end function

--**
-- Read the value of 0-based column `col` from the current row of `stmt`.
--
-- Parameters:
-- - `stmt`: prepared statement handle positioned at `EUSQL_ROW`.
-- - `col`: 0-based column index.
--
-- Returns:
-- Decoded Euphoria value: `integer`/`atom`, UTF-8 string, `sql_blob(bytes)`, or `SQL_NULL`.
public function stmt_col_value(atom stmt, integer col)
	integer ctype = c_func(C_EUSQL_COL_TYPE, {stmt, col})
	if ctype = EUSQL_TYPE_INTEGER then
		return c_func(C_EUSQL_COL_INT64, {stmt, col})
	elsif ctype = EUSQL_TYPE_FLOAT then
		return c_func(C_EUSQL_COL_DOUBLE, {stmt, col})
	elsif ctype = EUSQL_TYPE_TEXT then
		integer nbytes = c_func(C_EUSQL_COL_BYTES, {stmt, col})
		if nbytes <= 0 then
			return ""
		end if
		atom p = c_func(C_EUSQL_COL_TEXT, {stmt, col})
		if p = 0 then
			return ""
		end if
		return peek({p, nbytes})
	elsif ctype = EUSQL_TYPE_BLOB then
		integer nbytes = c_func(C_EUSQL_COL_BYTES, {stmt, col})
		if nbytes <= 0 then
			return sql_blob({})
		end if
		atom p = c_func(C_EUSQL_COL_BLOB, {stmt, col})
		if p = 0 then
			return sql_blob({})
		end if
		return sql_blob(peek({p, nbytes}))
	else
		return SQL_NULL
	end if
end function

--**
-- Read the entire current row of a prepared statement as a sequence of column values.
--
-- Parameters:
-- - `stmt`: prepared statement handle positioned at `EUSQL_ROW`.
--
-- Returns:
-- Sequence of column values in result order.
public function stmt_row(atom stmt)
	integer ncols = c_func(C_EUSQL_COL_COUNT, {stmt})
	sequence row = repeat(SQL_NULL, ncols)
	for i = 0 to ncols - 1 do
		row[i + 1] = stmt_col_value(stmt, i)
	end for
	return row
end function

--**
-- Read the current row as a sequence of `{column_name, value}` pairs (pure sequence, thread-safe).
--
-- Parameters:
-- - `stmt`: prepared statement handle positioned at `EUSQL_ROW`.
-- - `cols`: optional pre-fetched column names from `stmt_columns(stmt)`.
--
-- Returns:
-- Sequence of `{name, value}` pairs.
public function stmt_row_pairs(atom stmt, sequence cols = {})
	if length(cols) = 0 then
		cols = stmt_columns(stmt)
	end if
	integer ncols = length(cols)
	sequence row = repeat({"", SQL_NULL}, ncols)
	for i = 1 to ncols do
		row[i] = {cols[i], stmt_col_value(stmt, i - 1)}
	end for
	return row
end function

--**
-- Execute a prepared statement to completion and collect all returned rows.
--
-- Parameters:
-- - `stmt`: prepared statement handle (already bound if it has parameters).
--
-- Returns:
-- Sequence of rows on success, or `-1` on error (inspect `stmt_errcode()` / `stmt_errmsg()`).
public function stmt_query_all(atom stmt)
	sequence rows = {}
	while 1 do
		integer rc = stmt_step(stmt)
		if rc = EUSQL_ROW then
			rows = append(rows, stmt_row(stmt))
		elsif rc = EUSQL_DONE then
			exit
		else
			return -1
		end if
	end while
	return rows
end function

--**
-- Finalize a prepared statement and release its SQLite resources.
-- Safe to call with `0`.
--
-- Parameters:
-- - `stmt`: prepared statement handle.
--
-- Returns:
-- `EUSQL_OK` (`0`) on success, or a SQLite error code.
public function stmt_finalize(atom stmt)
	if stmt = 0 then
		return EUSQL_OK
	end if
	return c_func(C_EUSQL_FINALIZE, {stmt})
end function
