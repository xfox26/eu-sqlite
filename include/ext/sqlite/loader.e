--**
-- **Low-Level FFI Loader & Constants** (`namespace eusqlite_loader`).
--
-- Handles zero-config native library discovery (`<eu_root>/lib/`, `$EUDIR/lib/`, `./lib/`,
-- OS fallback — never calls `SetDllDirectoryW`), defines portable cross-architecture C types
-- (`EU_C_PTR`, `EU_C_INT64`), exports `EUSQL_*` status/type/open constants, and binds all
-- 30 flat C shim functions (`C_EUSQL_*`). Most applications should `include ext/sqlite/sqlite.e`
-- instead of importing this module directly.

namespace eusqlite_loader

include std/dll.e
include std/filesys.e
include std/machine.e
include std/os.e

-- Portable exact-width C integer types across all 6 target architectures
-- and Euphoria 4.1 / 4.2 `std/dll.e` versions (see EINS-011).
ifdef BITS64 then
	public constant
		-- Pointer-width unsigned integer FFI type (`C_POINTER`; 64-bit on `BITS64`, 32-bit on `BITS32`).
		EU_C_PTR = C_POINTER,
		-- Byte width of a C pointer (`8` on `BITS64`, `4` on `BITS32`).
		EU_PTR_BYTES = 8
elsedef
	public constant
		-- Pointer-width unsigned integer FFI type (`C_POINTER`; 64-bit on `BITS64`, 32-bit on `BITS32`).
		EU_C_PTR = C_POINTER,
		-- Byte width of a C pointer (`8` on `BITS64`, `4` on `BITS32`).
		EU_PTR_BYTES = 4
end ifdef

public constant
	-- Signed 64-bit integer type matching C `int64_t` across 32-bit and 64-bit builds.
	EU_C_INT64 = C_LONGLONG

-- Result codes matching `c_src/eusqlite.h`.
public constant
	-- Operation succeeded.
	EUSQL_OK         = 0,
	-- Generic SQLite runtime or SQL error.
	EUSQL_ERROR      = 1,
	-- Database file is locked by another writer.
	EUSQL_BUSY       = 5,
	-- Table in the database is locked.
	EUSQL_LOCKED     = 6,
	-- Operation was cancelled by `db_interrupt()`.
	EUSQL_INTERRUPT  = 9,
	-- Abort due to constraint violation (UNIQUE, FOREIGN KEY, CHECK, etc.).
	EUSQL_CONSTRAINT = 19,
	-- Library used incorrectly (e.g. invalid handle).
	EUSQL_MISUSE     = 21,
	-- `stmt_step()` has another row ready.
	EUSQL_ROW        = 100,
	-- `stmt_step()` has finished executing.
	EUSQL_DONE       = 101

-- SQLite fundamental column datatypes matching `c_src/eusqlite.h`.
public constant
	-- 64-bit signed integer column value.
	EUSQL_TYPE_INTEGER = 1,
	-- 64-bit IEEE-754 floating-point column value.
	EUSQL_TYPE_FLOAT   = 2,
	-- UTF-8 text string column value.
	EUSQL_TYPE_TEXT    = 3,
	-- Raw binary byte sequence column value.
	EUSQL_TYPE_BLOB    = 4,
	-- SQL NULL column value.
	EUSQL_TYPE_NULL    = 5

-- Open flags matching `c_src/eusqlite.h`.
public constant
	-- Open the database in read-only mode.
	EUSQL_OPEN_READONLY  = #00000001,
	-- Open the database for reading and writing.
	EUSQL_OPEN_READWRITE = #00000002,
	-- Create the database file if it does not exist.
	EUSQL_OPEN_CREATE    = #00000004,
	-- Default open flags (`READWRITE | CREATE`).
	EUSQL_OPEN_DEFAULT   = #00000006,
	-- Interpret the database path as a SQLite URI.
	EUSQL_OPEN_URI       = #00000040,
	-- Open the database as an in-memory database.
	EUSQL_OPEN_MEMORY    = #00000080

function parent_dir(sequence path)
	integer n = length(path)
	while n > 0 and path[n] != '/' and path[n] != '\\' do
		n -= 1
	end while
	if n <= 1 then
		return ""
	end if
	return path[1 .. n - 1]
end function

function exe_eu_root()
	sequence cmd = command_line()
	if length(cmd) < 1 or length(cmd[1]) = 0 then
		return ""
	end if
	sequence bin_dir = parent_dir(cmd[1])
	if length(bin_dir) = 0 then
		return ""
	end if
	return parent_dir(bin_dir)
end function

function join_lib_path(sequence base, sequence lib_name)
	if length(base) = 0 then
		return lib_name
	end if
	if base[$] = '/' or base[$] = '\\' then
		return base & "lib" & SLASH & lib_name
	end if
	return base & SLASH & "lib" & SLASH & lib_name
end function

--**
-- Locate and open a shared library using the canonical zero-config Bundle search order
-- (`<eu_root>/lib/`, `$EUDIR/lib/`, `./lib/`, then OS standard loader fallback).
-- Thread-safety note: never calls `SetDllDirectoryW`.
--
-- Parameters:
-- - `candidates`: sequence of library filenames to try (e.g. `{"libeusqlite.so", "libeusqlite.so.0"}`).
-- - `display_name`: human-readable extension name for diagnostics.
--
-- Returns:
-- Non-zero shared library handle from `open_dll()`, or `0` if none of the candidates could be loaded.
public function load_ext_library(sequence candidates, sequence display_name)
	sequence roots = {}
	sequence eu_root = exe_eu_root()
	object env_eudir = getenv("EUDIR")

	if length(eu_root) > 0 then
		roots = append(roots, eu_root)
	end if
	if atom(env_eudir) = 0 and length(env_eudir) > 0 then
		roots = append(roots, env_eudir)
	end if
	roots = append(roots, ".")

	-- 1) Explicit <root>/lib/<candidate> paths
	for r = 1 to length(roots) do
		for i = 1 to length(candidates) do
			sequence full_path = join_lib_path(roots[r], candidates[i])
			if file_exists(full_path) then
				atom lib = open_dll(full_path)
				if lib != 0 then
					return lib
				end if
			end if
		end for
	end for

	-- 2) OS standard loader fallback
	for i = 1 to length(candidates) do
		atom lib = open_dll(candidates[i])
		if lib != 0 then
			return lib
		end if
	end for

	return 0
end function

--**
-- Apply the `'+'` `cdecl` symbol prefix automatically on Windows 32-bit builds (`[EINS-002]`).
--
-- Parameters:
-- - `name`: bare C export name (e.g. `"eusql_open"`).
--
-- Returns:
-- `"+" & name` on Windows 32-bit, or `name` unchanged on all other platforms.
public function c_sym(sequence name)
	ifdef WINDOWS then
		ifdef BITS32 then
			-- Required for cdecl exports on Windows 32-bit (EINS-002 / RISK-021)
			return "+" & name
		end ifdef
	end ifdef
	return name
end function

--**
-- Cached native shared-library handle returned by `open_dll()` (`libeusqlite.so` / `eusqlite.dll`).
-- Populated lazily on first call to `get_eusqlite_dll()`.
public atom eusqlite_dll = 0

--**
-- Lazily load and return the native `eu-sqlite` shared library handle.
-- Aborts with an error message on `stderr` if the library cannot be found.
--
-- Returns:
-- Non-zero shared library handle (`libeusqlite.so` on Linux, `eusqlite.dll` on Windows).
public function get_eusqlite_dll()
	if eusqlite_dll != 0 then
		return eusqlite_dll
	end if
	sequence candidates
	ifdef WINDOWS then
		candidates = {"eusqlite.dll"}
	elsedef
		candidates = {"libeusqlite.so", "libeusqlite.so.0"}
	end ifdef
	eusqlite_dll = load_ext_library(candidates, "eu-sqlite")
	if eusqlite_dll = 0 then
		puts(2, "ERROR [eu-sqlite]: could not load shared library (expected lib/libeusqlite.so or lib/eusqlite.dll).\n")
		abort(1)
	end if
	return eusqlite_dll
end function

--**
-- Bind a C function exported by `eusqlite` using portable `cdecl` naming.
--
-- Parameters:
-- - `name`: C export symbol name (without `'+'` prefix).
-- - `args`: sequence of `std/dll.e` parameter type constants.
-- - `ret`: `std/dll.e` return type constant.
--
-- Returns:
-- Integer C routine ID suitable for `c_func()`.
public function eusqlite_bind_func(sequence name, sequence args, atom ret)
	atom lib = get_eusqlite_dll()
	return define_c_func(lib, c_sym(name), args, ret)
end function

--**
-- Bind a C procedure (void function) exported by `eusqlite` using portable `cdecl` naming.
--
-- Parameters:
-- - `name`: C export symbol name (without `'+'` prefix).
-- - `args`: sequence of `std/dll.e` parameter type constants.
--
-- Returns:
-- Integer C routine ID suitable for `c_proc()`.
public function eusqlite_bind_proc(sequence name, sequence args)
	atom lib = get_eusqlite_dll()
	return define_c_proc(lib, c_sym(name), args)
end function

public constant
	-- C shim binding: `const char *eusql_version(void)` — returns embedded SQLite version string.
	C_EUSQL_VERSION           = eusqlite_bind_func("eusql_version", {}, C_POINTER),
	-- C shim binding: `eusql_db_t eusql_open(const char *path, int flags)` — opens a database in serialized mode.
	C_EUSQL_OPEN              = eusqlite_bind_func("eusql_open", {C_POINTER, C_INT}, EU_C_PTR),
	-- C shim binding: `int eusql_close(eusql_db_t db)` — closes a database handle.
	C_EUSQL_CLOSE             = eusqlite_bind_func("eusql_close", {EU_C_PTR}, C_INT),
	-- C shim binding: `int eusql_exec(eusql_db_t db, const char *sql)` — executes one or more SQL statements.
	C_EUSQL_EXEC              = eusqlite_bind_func("eusql_exec", {EU_C_PTR, C_POINTER}, C_INT),
	-- C shim binding: `int eusql_errcode(void)` — returns calling thread's last SQLite error code.
	C_EUSQL_ERRCODE           = eusqlite_bind_func("eusql_errcode", {}, C_INT),
	-- C shim binding: `const char *eusql_errmsg(void)` — returns calling thread's copied error message (TLS).
	C_EUSQL_ERRMSG            = eusqlite_bind_func("eusql_errmsg", {}, C_POINTER),
	-- C shim binding: `int64_t eusql_last_insert_rowid(eusql_db_t db)` — returns rowid of last INSERT.
	C_EUSQL_LAST_INSERT_ROWID = eusqlite_bind_func("eusql_last_insert_rowid", {EU_C_PTR}, EU_C_INT64),
	-- C shim binding: `int eusql_changes(eusql_db_t db)` — returns rows affected by last DML statement.
	C_EUSQL_CHANGES           = eusqlite_bind_func("eusql_changes", {EU_C_PTR}, C_INT),
	-- C shim binding: `int eusql_busy_timeout(eusql_db_t db, int ms)` — sets busy retry timeout in milliseconds.
	C_EUSQL_BUSY_TIMEOUT      = eusqlite_bind_func("eusql_busy_timeout", {EU_C_PTR, C_INT}, C_INT),
	-- C shim binding: `void eusql_interrupt(eusql_db_t db)` — cancels pending SQL operation on `db` (cross-thread safe).
	C_EUSQL_INTERRUPT         = eusqlite_bind_proc("eusql_interrupt", {EU_C_PTR}),
	-- C shim binding: `int eusql_backup(eusql_db_t src, const char *dest_path)` — online backup to file path.
	C_EUSQL_BACKUP            = eusqlite_bind_func("eusql_backup", {EU_C_PTR, C_POINTER}, C_INT),
	-- C shim binding: `int eusql_backup_db(eusql_db_t src, eusql_db_t dest)` — online backup between two open handles.
	C_EUSQL_BACKUP_DB         = eusqlite_bind_func("eusql_backup_db", {EU_C_PTR, EU_C_PTR}, C_INT),
	-- C shim binding: `eusql_stmt_t eusql_prepare(eusql_db_t db, const char *sql, int sql_len)` — compiles SQL statement.
	C_EUSQL_PREPARE           = eusqlite_bind_func("eusql_prepare", {EU_C_PTR, C_POINTER, C_INT}, EU_C_PTR),
	-- C shim binding: `int eusql_reset(eusql_stmt_t stmt)` — resets statement cursor (preserves bindings).
	C_EUSQL_RESET             = eusqlite_bind_func("eusql_reset", {EU_C_PTR}, C_INT),
	-- C shim binding: `int eusql_clear_bindings(eusql_stmt_t stmt)` — resets all bound parameters to SQL NULL.
	C_EUSQL_CLEAR_BINDINGS    = eusqlite_bind_func("eusql_clear_bindings", {EU_C_PTR}, C_INT),
	-- C shim binding: `int eusql_finalize(eusql_stmt_t stmt)` — frees prepared statement resources.
	C_EUSQL_FINALIZE          = eusqlite_bind_func("eusql_finalize", {EU_C_PTR}, C_INT),
	-- C shim binding: `int eusql_bind_null(eusql_stmt_t stmt, int index)` — binds SQL NULL at 1-based `index`.
	C_EUSQL_BIND_NULL         = eusqlite_bind_func("eusql_bind_null", {EU_C_PTR, C_INT}, C_INT),
	-- C shim binding: `int eusql_bind_int64(eusql_stmt_t stmt, int index, int64_t val)` — binds signed 64-bit integer.
	C_EUSQL_BIND_INT64        = eusqlite_bind_func("eusql_bind_int64", {EU_C_PTR, C_INT, EU_C_INT64}, C_INT),
	-- C shim binding: `int eusql_bind_double(eusql_stmt_t stmt, int index, double val)` — binds IEEE-754 double.
	C_EUSQL_BIND_DOUBLE       = eusqlite_bind_func("eusql_bind_double", {EU_C_PTR, C_INT, C_DOUBLE}, C_INT),
	-- C shim binding: `int eusql_bind_text(eusql_stmt_t stmt, int index, const char *txt, int len)` — binds UTF-8 text (copied via `SQLITE_TRANSIENT`).
	C_EUSQL_BIND_TEXT         = eusqlite_bind_func("eusql_bind_text", {EU_C_PTR, C_INT, C_POINTER, C_INT}, C_INT),
	-- C shim binding: `int eusql_bind_blob(eusql_stmt_t stmt, int index, const void *data, int len)` — binds raw binary bytes (copied via `SQLITE_TRANSIENT`).
	C_EUSQL_BIND_BLOB         = eusqlite_bind_func("eusql_bind_blob", {EU_C_PTR, C_INT, C_POINTER, C_INT}, C_INT),
	-- C shim binding: `int eusql_step(eusql_stmt_t stmt)` — advances statement execution (`EUSQL_ROW`/`EUSQL_DONE`).
	C_EUSQL_STEP              = eusqlite_bind_func("eusql_step", {EU_C_PTR}, C_INT),
	-- C shim binding: `int eusql_col_count(eusql_stmt_t stmt)` — returns number of result columns.
	C_EUSQL_COL_COUNT         = eusqlite_bind_func("eusql_col_count", {EU_C_PTR}, C_INT),
	-- C shim binding: `const char *eusql_col_name(eusql_stmt_t stmt, int col)` — returns 0-based column name string.
	C_EUSQL_COL_NAME          = eusqlite_bind_func("eusql_col_name", {EU_C_PTR, C_INT}, C_POINTER),
	-- C shim binding: `int eusql_col_type(eusql_stmt_t stmt, int col)` — returns fundamental column datatype (`EUSQL_TYPE_*`).
	C_EUSQL_COL_TYPE          = eusqlite_bind_func("eusql_col_type", {EU_C_PTR, C_INT}, C_INT),
	-- C shim binding: `int64_t eusql_col_int64(eusql_stmt_t stmt, int col)` — reads column as signed 64-bit integer.
	C_EUSQL_COL_INT64         = eusqlite_bind_func("eusql_col_int64", {EU_C_PTR, C_INT}, EU_C_INT64),
	-- C shim binding: `double eusql_col_double(eusql_stmt_t stmt, int col)` — reads column as IEEE-754 double.
	C_EUSQL_COL_DOUBLE        = eusqlite_bind_func("eusql_col_double", {EU_C_PTR, C_INT}, C_DOUBLE),
	-- C shim binding: `const char *eusql_col_text(eusql_stmt_t stmt, int col)` — returns pointer to UTF-8 column bytes.
	C_EUSQL_COL_TEXT          = eusqlite_bind_func("eusql_col_text", {EU_C_PTR, C_INT}, C_POINTER),
	-- C shim binding: `const void *eusql_col_blob(eusql_stmt_t stmt, int col)` — returns pointer to raw binary column bytes.
	C_EUSQL_COL_BLOB          = eusqlite_bind_func("eusql_col_blob", {EU_C_PTR, C_INT}, C_POINTER),
	-- C shim binding: `int eusql_col_bytes(eusql_stmt_t stmt, int col)` — returns byte length of text or blob column.
	C_EUSQL_COL_BYTES         = eusqlite_bind_func("eusql_col_bytes", {EU_C_PTR, C_INT}, C_INT)
