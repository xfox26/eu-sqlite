# eu-sqlite — API Reference

> Auto-generated from `--**` docstrings in `include/ext/sqlite/` by `gen_ext_docs.py`.

## Modules

| Module | Summary | Exports |
| :--- | :--- | :--- |
| [`sqlite.e`](#sqlitee) | **Layer 1 — Simple API ("Euphoria style")** for `eu-sqlite` (`namespace sqlite`). | 19 routines, 0 constants |
| [`stmt.e`](#stmte) | **Layer 2 — Complete API (Prepared Statements & Value Sentinels)** (`namespace sqlite_stmt`). | 19 routines, 2 constants |
| [`sqlite_threaded.e`](#sqlite_threadede) | **Layer 2 — Threaded API (Writer Actor & Parallel WAL Read Pool)** (`namespace sqlite_threaded`). | 10 routines, 0 constants |
| [`loader.e`](#loadere) | **Low-Level FFI Loader & Constants** (`namespace eusqlite_loader`). | 5 routines, 53 constants, 1 variable |

## `sqlite.e`

**Layer 1 — Simple API ("Euphoria style")** for `eu-sqlite` (`namespace sqlite`).

Recommended entry point for everyday database usage: `include ext/sqlite/sqlite.e`.
Opens on-disk databases with sensible defaults (`WAL`, `busy_timeout=5000`, `foreign_keys=ON`),
exposes zero C structs or raw pointers, and automatically re-exports
`ext/sqlite/stmt.e` (Layer 2 prepared statements & `SQL_NULL`/`sql_blob`) and
`ext/sqlite/loader.e` (`EUSQL_*` status/type/open constants).

For multithreaded writes and parallel WAL reads, also import `ext/sqlite/sqlite_threaded.e`.

### Routines

#### `db_version`

```euphoria
public function db_version()
```

Return the embedded SQLite engine version string (e.g., `"3.55.0"`).

Returns:
UTF-8 version string.

#### `db_errcode`

```euphoria
public function db_errcode()
```

Return the SQLite error code captured on the current OS thread by the most recent call.

Returns:
Integer error code (`EUSQL_OK`, `EUSQL_ERROR`, `EUSQL_BUSY`, `EUSQL_CONSTRAINT`, etc.).

#### `db_errmsg`

```euphoria
public function db_errmsg()
```

Return the SQLite error message captured on the current OS thread by the most recent call.
Backed by a `_Thread_local` buffer in the C shim (`[RISK-042]`).

Returns:
UTF-8 error message string, or `""` when the last call succeeded.

#### `db_open`

```euphoria
public function db_open(sequence path, sequence opts = {})
```

Open an embedded SQLite database (`":memory:"` or a filesystem path).
For writable on-disk databases, applies `PRAGMA journal_mode=WAL`,
`PRAGMA busy_timeout=5000`, and `PRAGMA foreign_keys=ON` automatically unless disabled in `opts`.

Parameters:
- `path`: filesystem path or `":memory:"`.
- `opts`: optional sequence of `{key, value}` pairs:
  - `{"wal", 0|1}` (default `1` for writable on-disk databases)
  - `{"busy_timeout", ms}` (default `5000`)
  - `{"foreign_keys", 0|1}` (default `1`)
  - `{"readonly", 0|1}` (default `0`)
  - `{"create", 0|1}` (default `1`)
  - `{"uri", 0|1}` (default `0`)
  - `{"flags", raw_flags}` (optional raw `EUSQL_OPEN_*` bitmask override)

Returns:
Non-zero database handle on success, or `0` on failure (check `db_errmsg()`).

Example:
```euphoria
include ext/sqlite/sqlite.e
atom db = db_open(":memory:")
db_exec(db, "CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)")
db_exec(db, "INSERT INTO users (name) VALUES (?1)", {"Alice"})
sequence rows = db_query(db, "SELECT id, name FROM users")
db_close(db)
```

#### `db_close`

```euphoria
public function db_close(atom db)
```

Close a database handle and release its SQLite resources.
Safe to call with `0`.

Parameters:
- `db`: database handle returned by `db_open()`.

Returns:
`EUSQL_OK` (`0`) on success, or a SQLite error code (e.g. `EUSQL_BUSY` if statements remain unfinalized).

#### `db_last_insert_rowid`

```euphoria
public function db_last_insert_rowid(atom db)
```

Return the rowid of the most recent successful `INSERT` on `db`.

Parameters:
- `db`: database handle.

Returns:
64-bit signed rowid (`0` if none or invalid handle).

#### `db_changes`

```euphoria
public function db_changes(atom db)
```

Return the number of rows inserted, updated, or deleted by the most recent statement on `db`.

Parameters:
- `db`: database handle.

Returns:
Integer row count.

#### `db_busy_timeout`

```euphoria
public function db_busy_timeout(atom db, integer ms)
```

Set the busy retry timeout (in milliseconds) for lock contention on `db`.

Parameters:
- `db`: database handle.
- `ms`: timeout in milliseconds (`0` disables waiting).

Returns:
`EUSQL_OK` (`0`) on success, or a SQLite error code.

#### `db_interrupt`

```euphoria
public procedure db_interrupt(atom db)
```

Cancel any pending SQLite operation executing on `db` (safe to call from another OS thread).
The interrupted call returns `EUSQL_INTERRUPT`.

Parameters:
- `db`: database handle.

#### `db_backup`

```euphoria
public function db_backup(atom src_db, sequence dest_path)
```

Perform an online backup of `src_db` to the database file at `dest_path`
using SQLite's incremental `sqlite3_backup_*` API (safe while WAL readers/writers are active).

Parameters:
- `src_db`: open source database handle.
- `dest_path`: destination database file path (created if missing).

Returns:
`EUSQL_OK` (`0`) on success, or a SQLite error code.

#### `db_backup_db`

```euphoria
public function db_backup_db(atom src_db, atom dest_db)
```

Perform an online backup from one open database handle to another (including `:memory:`).

Parameters:
- `src_db`: open source database handle.
- `dest_db`: open destination database handle (must differ from `src_db`).

Returns:
`EUSQL_OK` (`0`) on success, or a SQLite error code.

#### `db_exec`

```euphoria
public function db_exec(atom db, sequence sql, sequence params = {})
```

Execute a SQL statement (supports multi-statement scripts when `params` is empty,
or parameterized single statements when `params` is non-empty).

Parameters:
- `db`: database handle.
- `sql`: UTF-8 SQL string.
- `params`: optional positional parameter sequence (default `{}`).

Returns:
`EUSQL_OK` (`0`) on success, or a SQLite error code (inspect `db_errmsg()`).

#### `db_query`

```euphoria
public function db_query(atom db, sequence sql, sequence params = {})
```

Execute a query and return all result rows as a sequence of row sequences.

Parameters:
- `db`: database handle.
- `sql`: UTF-8 SQL query.
- `params`: optional positional parameter sequence (default `{}`).

Returns:
Sequence of rows on success (empty `{}` when no rows match), or `-1` on error (check `db_errmsg()`).

#### `db_query_one`

```euphoria
public function db_query_one(atom db, sequence sql, sequence params = {})
```

Execute a query and return the first row, or `{}` if no rows matched (`-1` on error).

Parameters:
- `db`: database handle.
- `sql`: UTF-8 SQL query.
- `params`: optional positional parameter sequence (default `{}`).

Returns:
First row sequence, `{}` if empty, or `-1` on error (check `db_errmsg()`).

#### `db_scalar`

```euphoria
public function db_scalar(atom db, sequence sql, sequence params = {}, object default_val = SQL_NULL)
```

Execute a query and return the first column of the first row.

Parameters:
- `db`: database handle.
- `sql`: UTF-8 SQL query.
- `params`: optional positional parameter sequence (default `{}`).
- `default_val`: returned when no rows match or on error (default `SQL_NULL`).

Returns:
Scalar column value (`integer`/`atom`, string, `sql_blob`, or `SQL_NULL`), or `default_val`.

#### `db_begin`

```euphoria
public function db_begin(atom db, sequence mode = "IMMEDIATE")
```

Begin a database transaction.

Parameters:
- `db`: database handle.
- `mode`: transaction mode (`"DEFERRED"`, `"IMMEDIATE"`, or `"EXCLUSIVE"`; default `"IMMEDIATE"`).

Returns:
`EUSQL_OK` (`0`) on success, or a SQLite error code.

#### `db_commit`

```euphoria
public function db_commit(atom db)
```

Commit the active database transaction.

Parameters:
- `db`: database handle.

Returns:
`EUSQL_OK` (`0`) on success, or a SQLite error code.

#### `db_rollback`

```euphoria
public function db_rollback(atom db)
```

Roll back the active database transaction.

Parameters:
- `db`: database handle.

Returns:
`EUSQL_OK` (`0`) on success, or a SQLite error code.

#### `db_transaction`

```euphoria
public function db_transaction(atom db, integer rid, sequence args = {}, sequence mode = "IMMEDIATE")
```

Run function `rid` inside a transaction with automatic rollback on failure or crash.
Uses `std/try.e` (`try_call`) so runtime errors or `crash()` roll back cleanly without
terminating the caller process. `rid` is called as `func(atom db, ...)`.

Parameters:
- `db`: database handle.
- `rid`: `routine_id` of a Euphoria function taking `db` followed by `args`.
- `args`: optional extra argument sequence (default `{}`).
- `mode`: transaction mode (`"IMMEDIATE"`, `"DEFERRED"`, or `"EXCLUSIVE"`).

Returns:
A 2-element sequence `{TRY_OK, return_value}` if committed,
or `{TRY_ERROR, error_message}` if rolled back.

Example:
```euphoria
function transfer(atom db, integer src, integer dst, integer amount)
    if db_exec(db, "UPDATE acct SET bal = bal - ?1 WHERE id = ?2", {amount, src}) != EUSQL_OK then
        crash(db_errmsg())
    end if
    return db_exec(db, "UPDATE acct SET bal = bal + ?1 WHERE id = ?2", {amount, dst})
end function

sequence r = db_transaction(db, routine_id("transfer"), {1, 2, 50})
```

## `stmt.e`

**Layer 2 — Complete API (Prepared Statements & Value Sentinels)** (`namespace sqlite_stmt`).

Provides full control over reusable compiled SQL statements (`stmt_prepare`, `stmt_bind`,
`stmt_step`, `stmt_reset`, `stmt_clear_bindings`, `stmt_columns`, `stmt_row_pairs`,
`stmt_finalize`) plus explicit type wrappers (`SQL_NULL` / `is_sql_null`,
`sql_blob` / `is_sql_blob` / `blob_bytes`). Automatically re-exported by `ext/sqlite/sqlite.e`.

**Thread-safety note:** do not share a single `stmt` handle across OS threads.

### Constants

| Name | Value | Description |
| :--- | :--- | :--- |
| `SQL_NULL` | `{"__EUSQL_NULL__"}` | Sentinel value representing SQL `NULL` (distinguishable from `0` and `""`). |
| `SQL_BLOB_TAG` | `"__EUSQL_BLOB__"` | Internal tag identifying a wrapped binary BLOB value returned by `sql_blob()`. |

### Routines

#### `is_sql_null`

```euphoria
public function is_sql_null(object x)
```

Return `1` if `x` is the `SQL_NULL` sentinel, `0` otherwise.

Parameters:
- `x`: any Euphoria object.

Returns:
`1` when `x` equals `SQL_NULL`, `0` otherwise.

Example:
```euphoria
if is_sql_null(row[2]) then
    puts(1, "value is NULL\n")
end if
```

#### `sql_blob`

```euphoria
public function sql_blob(sequence bytes)
```

Wrap a raw byte sequence so `stmt_bind()` and `db_exec()`/`db_query()` bind it as SQL `BLOB`.

Parameters:
- `bytes`: sequence of byte integers (`0..255`), may contain embedded `0` bytes.

Returns:
A tagged BLOB sequence `{SQL_BLOB_TAG, bytes}` safe to pass across threads.

Example:
```euphoria
db_exec(db, "INSERT INTO files (data) VALUES (?1)", {sql_blob({0, 1, 255, 0})})
```

#### `is_sql_blob`

```euphoria
public function is_sql_blob(object x)
```

Return `1` if `x` is a BLOB wrapper created by `sql_blob()` or returned from a `BLOB` column.

Parameters:
- `x`: any Euphoria object.

Returns:
`1` if `x` is a tagged BLOB, `0` otherwise.

#### `blob_bytes`

```euphoria
public function blob_bytes(sequence x)
```

Extract the raw byte sequence from a tagged BLOB wrapper (or return `bytes` as-is if already raw).

Parameters:
- `x`: a tagged BLOB returned by `sql_blob()` or a `BLOB` column query result.

Returns:
The underlying sequence of byte integers.

#### `stmt_errcode`

```euphoria
public function stmt_errcode()
```

Return the SQLite error code captured on the current OS thread by the most recent call.

Returns:
Integer error code (`EUSQL_OK`, `EUSQL_ERROR`, `EUSQL_BUSY`, `EUSQL_CONSTRAINT`, etc.).

#### `stmt_errmsg`

```euphoria
public function stmt_errmsg()
```

Return the SQLite error message captured on the current OS thread by the most recent call.
Backed by a `_Thread_local` buffer in the C shim (`[RISK-042]`).

Returns:
UTF-8 string describing the last error, or `""` when the last call succeeded.

#### `stmt_prepare`

```euphoria
public function stmt_prepare(atom db, sequence sql)
```

Compile a SQL statement into a reusable prepared statement handle.

Parameters:
- `db`: database handle returned by `db_open()`.
- `sql`: UTF-8 SQL statement text.

Returns:
Non-zero statement handle on success, or `0` on failure (check `stmt_errmsg()`).

Example:
```euphoria
atom st = stmt_prepare(db, "INSERT INTO users (name) VALUES (?1)")
```

#### `stmt_bind`

```euphoria
public function stmt_bind(atom stmt, integer index, object val)
```

Bind a single parameter at 1-based position `index` using smart type mapping:
- `SQL_NULL` -> SQL `NULL`
- `sql_blob(bytes)` -> SQL `BLOB` (handles embedded `0` bytes and empty blobs)
- `integer` or exact 64-bit integral `atom` -> SQL `INTEGER` (`int64_t`)
- fractional / out-of-range `atom` -> SQL `REAL` (`double`)
- `sequence` -> SQL `TEXT` (UTF-8 bytes)

Parameters:
- `stmt`: prepared statement handle.
- `index`: 1-based parameter position.
- `val`: Euphoria value to bind.

Returns:
`EUSQL_OK` (`0`) on success, or a SQLite error code on failure.

#### `stmt_bind_all`

```euphoria
public function stmt_bind_all(atom stmt, sequence params)
```

Bind a sequence of positional parameters (`params[1]` -> `?1`, `params[2]` -> `?2`, ...).

Parameters:
- `stmt`: prepared statement handle.
- `params`: sequence of Euphoria values.

Returns:
`EUSQL_OK` (`0`) on success, or the first SQLite error code encountered.

#### `stmt_step`

```euphoria
public function stmt_step(atom stmt)
```

Advance a prepared statement by one step.

Parameters:
- `stmt`: prepared statement handle.

Returns:
`EUSQL_ROW` (`100`) if a row is available, `EUSQL_DONE` (`101`) when finished,
`EUSQL_INTERRUPT` (`9`) if cancelled, or a SQLite error code.

#### `stmt_reset`

```euphoria
public function stmt_reset(atom stmt)
```

Reset a prepared statement so it can be executed again (keeps existing bindings).

Parameters:
- `stmt`: prepared statement handle.

Returns:
`EUSQL_OK` (`0`) on success, or a SQLite error code.

#### `stmt_clear_bindings`

```euphoria
public function stmt_clear_bindings(atom stmt)
```

Reset all bound parameters of a prepared statement back to SQL `NULL`.

Parameters:
- `stmt`: prepared statement handle.

Returns:
`EUSQL_OK` (`0`) on success, or a SQLite error code.

#### `stmt_col_count`

```euphoria
public function stmt_col_count(atom stmt)
```

Return the number of result columns in a prepared statement.

Parameters:
- `stmt`: prepared statement handle.

Returns:
Column count (`0` for non-query statements or invalid handle).

#### `stmt_columns`

```euphoria
public function stmt_columns(atom stmt)
```

Return the column names of a prepared statement as a sequence of strings.

Parameters:
- `stmt`: prepared statement handle.

Returns:
Sequence of column name strings in result order.

#### `stmt_col_value`

```euphoria
public function stmt_col_value(atom stmt, integer col)
```

Read the value of 0-based column `col` from the current row of `stmt`.

Parameters:
- `stmt`: prepared statement handle positioned at `EUSQL_ROW`.
- `col`: 0-based column index.

Returns:
Decoded Euphoria value: `integer`/`atom`, UTF-8 string, `sql_blob(bytes)`, or `SQL_NULL`.

#### `stmt_row`

```euphoria
public function stmt_row(atom stmt)
```

Read the entire current row of a prepared statement as a sequence of column values.

Parameters:
- `stmt`: prepared statement handle positioned at `EUSQL_ROW`.

Returns:
Sequence of column values in result order.

#### `stmt_row_pairs`

```euphoria
public function stmt_row_pairs(atom stmt, sequence cols = {})
```

Read the current row as a sequence of `{column_name, value}` pairs (pure sequence, thread-safe).

Parameters:
- `stmt`: prepared statement handle positioned at `EUSQL_ROW`.
- `cols`: optional pre-fetched column names from `stmt_columns(stmt)`.

Returns:
Sequence of `{name, value}` pairs.

#### `stmt_query_all`

```euphoria
public function stmt_query_all(atom stmt)
```

Execute a prepared statement to completion and collect all returned rows.

Parameters:
- `stmt`: prepared statement handle (already bound if it has parameters).

Returns:
Sequence of rows on success, or `-1` on error (inspect `stmt_errcode()` / `stmt_errmsg()`).

#### `stmt_finalize`

```euphoria
public function stmt_finalize(atom stmt)
```

Finalize a prepared statement and release its SQLite resources.
Safe to call with `0`.

Parameters:
- `stmt`: prepared statement handle.

Returns:
`EUSQL_OK` (`0`) on success, or a SQLite error code.

## `sqlite_threaded.e`

**Layer 2 — Threaded API (Writer Actor & Parallel WAL Read Pool)** (`namespace sqlite_threaded`).

Built directly on `std/thread.e` for high-concurrency WAL workloads:
- **Writer Actor (`db_writer_*`):** dedicated OS thread reading from a bounded channel
  (`queue_cap`, default `256`) for backpressure (`[RISK-041]`) and group-commit batching.
- **Parallel WAL Read Pool (`db_read_pool_*` / `db_pool_*`):** independent read-only
  WAL connection per worker thread with deadlock-free `db_pool_map_queries()`.

All handles and channel messages are pure Euphoria sequences (zero `std/map.e` cross-thread risk).

### Routines

#### `db_writer_start`

```euphoria
public function db_writer_start(sequence path, sequence opts = {})
```

Start a dedicated Writer Actor thread for serialized, batched WAL writes with
bounded-buffer backpressure (`[RISK-041]`).

Parameters:
- `path`: database file path (WAL enabled by default).
- `opts`: optional sequence of `{key, value}` pairs:
  - `{"queue_cap", n}` — bounded channel capacity (default `256`, minimum `1`).
  - `{"batch_size", n}` — max commands per transaction batch (default `64`).
  - `{"batch_ms", ms}` — max batching window in milliseconds (default `10`).
  - `{"wal", 0|1}` — enable WAL journal mode (default `1`).
  - `{"busy_timeout", ms}` — SQLite busy timeout (default `5000`).
  - `{"foreign_keys", 0|1}` — enable foreign key checks (default `1`).

Returns:
Writer handle sequence to pass to `db_writer_*` functions and `db_writer_stop()`.

#### `db_writer_exec`

```euphoria
public function db_writer_exec(sequence writer, sequence sql, sequence params = {})
```

Enqueue a fire-and-forget write statement on the Writer Actor.
Blocks if the bounded queue is full (backpressure).

Parameters:
- `writer`: handle returned by `db_writer_start()`.
- `sql`: UTF-8 SQL write statement.
- `params`: optional positional parameter sequence (default `{}`).

Returns:
`CHAN_OK` (`1`) when queued, or `CHAN_CLOSED` (`-1`) if the writer is stopping/stopped.

#### `db_writer_try_exec`

```euphoria
public function db_writer_try_exec(sequence writer, sequence sql, sequence params = {})
```

Non-blocking attempt to enqueue a write statement on the Writer Actor.

Parameters:
- `writer`: handle returned by `db_writer_start()`.
- `sql`: UTF-8 SQL write statement.
- `params`: optional positional parameter sequence (default `{}`).

Returns:
`CHAN_OK` (`1`) if queued, `CHAN_FULL` (`0`) if bounded queue is full, or `CHAN_CLOSED` (`-1`).

#### `db_writer_exec_sync`

```euphoria
public function db_writer_exec_sync(sequence writer, sequence sql, sequence params = {})
```

Execute a write statement synchronously on the Writer Actor and wait until committed.
Forces immediate batch commit so the caller does not wait for the full `batch_ms` window.

Parameters:
- `writer`: handle returned by `db_writer_start()`.
- `sql`: UTF-8 SQL write statement.
- `params`: optional positional parameter sequence (default `{}`).

Returns:
`{EUSQL_OK, last_insert_rowid, changes}` on commit, or `{errcode, errmsg, 0}` on failure.

#### `db_writer_flush`

```euphoria
public function db_writer_flush(sequence writer)
```

Wait until all previously queued writes on the Writer Actor have been committed.

Parameters:
- `writer`: handle returned by `db_writer_start()`.

Returns:
`{EUSQL_OK, total_executed, 0}` on success, or `{errcode, errmsg, 0}` on failure.

#### `db_writer_stop`

```euphoria
public function db_writer_stop(sequence writer)
```

Gracefully stop the Writer Actor: closes the command queue, waits for all buffered
writes to drain and commit, joins the worker thread, and frees the channel.

Parameters:
- `writer`: handle returned by `db_writer_start()`.

Returns:
Total number of executed statements on success, or `-1` on worker failure.

#### `db_read_pool_create`

```euphoria
public function db_read_pool_create(sequence path, integer num_workers = 0, sequence opts = {})
```

Create a parallel WAL Read Pool where each worker owns an independent read-only connection.

Parameters:
- `path`: path to an existing SQLite database (recommended: WAL mode).
- `num_workers`: worker thread count (`<= 0` selects `min(thread_cpu_count(), 4)`).
- `opts`: optional `{key, value}` pairs:
  - `{"queue_cap", n}` — bounded request queue capacity (default `max(16, num_workers * 8)`).
  - `{"busy_timeout", ms}` — SQLite busy timeout (default `5000`).

Returns:
Read pool handle sequence to pass to `db_pool_query()`, `db_pool_map_queries()`, and `db_read_pool_shutdown()`.

#### `db_pool_query`

```euphoria
public function db_pool_query(sequence pool, sequence sql, sequence params = {})
```

Execute a single read-only query on the Read Pool and return its result.

Parameters:
- `pool`: handle returned by `db_read_pool_create()`.
- `sql`: UTF-8 SQL read query.
- `params`: optional positional parameter sequence (default `{}`).

Returns:
`{EUSQL_OK, rows}` on success, or `{errcode, errmsg}` on failure.

#### `db_pool_map_queries`

```euphoria
public function db_pool_map_queries(sequence pool, sequence queries)
```

Execute a batch of read-only queries in parallel across the Read Pool, preserving input order.
Uses interleaved `chan_select` send/receive so it never deadlocks even when `length(queries) > queue_cap`.

Parameters:
- `pool`: handle returned by `db_read_pool_create()`.
- `queries`: sequence where each element is either a SQL string `"SELECT ..."` or `{sql, params}`.

Returns:
Sequence of `{EUSQL_OK, rows}` / `{errcode, errmsg}` results aligned with `queries`.

#### `db_read_pool_shutdown`

```euphoria
public procedure db_read_pool_shutdown(sequence pool)
```

Gracefully shut down a Read Pool: closes the request queue, joins all worker threads,
and destroys the shared channel.

Parameters:
- `pool`: handle returned by `db_read_pool_create()`.

## `loader.e`

**Low-Level FFI Loader & Constants** (`namespace eusqlite_loader`).

Handles zero-config native library discovery (`<eu_root>/lib/`, `$EUDIR/lib/`, `./lib/`,
OS fallback — never calls `SetDllDirectoryW`), defines portable cross-architecture C types
(`EU_C_PTR`, `EU_C_INT64`), exports `EUSQL_*` status/type/open constants, and binds all
30 flat C shim functions (`C_EUSQL_*`). Most applications should `include ext/sqlite/sqlite.e`
instead of importing this module directly.

### Variables

| Name | Type | Default | Description |
| :--- | :--- | :--- | :--- |
| `eusqlite_dll` | `atom` | `0` | Cached native shared-library handle returned by `open_dll()` (`libeusqlite.so` / `eusqlite.dll`). Populated lazily on first call to `get_eusqlite_dll()`. |

### Constants

| Name | Value | Description |
| :--- | :--- | :--- |
| `EU_C_PTR` | `C_POINTER` | Pointer-width unsigned integer FFI type (`C_POINTER`; 64-bit on `BITS64`, 32-bit on `BITS32`). |
| `EU_PTR_BYTES` | `8 / 4` | Byte width of a C pointer (`8` on `BITS64`, `4` on `BITS32`). |
| `EU_C_INT64` | `C_LONGLONG` | Signed 64-bit integer type matching C `int64_t` across 32-bit and 64-bit builds. |
| `EUSQL_OK` | `0` | Operation succeeded. |
| `EUSQL_ERROR` | `1` | Generic SQLite runtime or SQL error. |
| `EUSQL_BUSY` | `5` | Database file is locked by another writer. |
| `EUSQL_LOCKED` | `6` | Table in the database is locked. |
| `EUSQL_INTERRUPT` | `9` | Operation was cancelled by `db_interrupt()`. |
| `EUSQL_CONSTRAINT` | `19` | Abort due to constraint violation (UNIQUE, FOREIGN KEY, CHECK, etc.). |
| `EUSQL_MISUSE` | `21` | Library used incorrectly (e.g. invalid handle). |
| `EUSQL_ROW` | `100` | `stmt_step()` has another row ready. |
| `EUSQL_DONE` | `101` | `stmt_step()` has finished executing. |
| `EUSQL_TYPE_INTEGER` | `1` | 64-bit signed integer column value. |
| `EUSQL_TYPE_FLOAT` | `2` | 64-bit IEEE-754 floating-point column value. |
| `EUSQL_TYPE_TEXT` | `3` | UTF-8 text string column value. |
| `EUSQL_TYPE_BLOB` | `4` | Raw binary byte sequence column value. |
| `EUSQL_TYPE_NULL` | `5` | SQL NULL column value. |
| `EUSQL_OPEN_READONLY` | `#00000001` | Open the database in read-only mode. |
| `EUSQL_OPEN_READWRITE` | `#00000002` | Open the database for reading and writing. |
| `EUSQL_OPEN_CREATE` | `#00000004` | Create the database file if it does not exist. |
| `EUSQL_OPEN_DEFAULT` | `#00000006` | Default open flags (`READWRITE \| CREATE`). |
| `EUSQL_OPEN_URI` | `#00000040` | Interpret the database path as a SQLite URI. |
| `EUSQL_OPEN_MEMORY` | `#00000080` | Open the database as an in-memory database. |
| `C_EUSQL_VERSION` | — | C shim binding: `const char *eusql_version(void)` — returns embedded SQLite version string. |
| `C_EUSQL_OPEN` | — | C shim binding: `eusql_db_t eusql_open(const char *path, int flags)` — opens a database in serialized mode. |
| `C_EUSQL_CLOSE` | — | C shim binding: `int eusql_close(eusql_db_t db)` — closes a database handle. |
| `C_EUSQL_EXEC` | — | C shim binding: `int eusql_exec(eusql_db_t db, const char *sql)` — executes one or more SQL statements. |
| `C_EUSQL_ERRCODE` | — | C shim binding: `int eusql_errcode(void)` — returns calling thread's last SQLite error code. |
| `C_EUSQL_ERRMSG` | — | C shim binding: `const char *eusql_errmsg(void)` — returns calling thread's copied error message (TLS). |
| `C_EUSQL_LAST_INSERT_ROWID` | — | C shim binding: `int64_t eusql_last_insert_rowid(eusql_db_t db)` — returns rowid of last INSERT. |
| `C_EUSQL_CHANGES` | — | C shim binding: `int eusql_changes(eusql_db_t db)` — returns rows affected by last DML statement. |
| `C_EUSQL_BUSY_TIMEOUT` | — | C shim binding: `int eusql_busy_timeout(eusql_db_t db, int ms)` — sets busy retry timeout in milliseconds. |
| `C_EUSQL_INTERRUPT` | — | C shim binding: `void eusql_interrupt(eusql_db_t db)` — cancels pending SQL operation on `db` (cross-thread safe). |
| `C_EUSQL_BACKUP` | — | C shim binding: `int eusql_backup(eusql_db_t src, const char *dest_path)` — online backup to file path. |
| `C_EUSQL_BACKUP_DB` | — | C shim binding: `int eusql_backup_db(eusql_db_t src, eusql_db_t dest)` — online backup between two open handles. |
| `C_EUSQL_PREPARE` | — | C shim binding: `eusql_stmt_t eusql_prepare(eusql_db_t db, const char *sql, int sql_len)` — compiles SQL statement. |
| `C_EUSQL_RESET` | — | C shim binding: `int eusql_reset(eusql_stmt_t stmt)` — resets statement cursor (preserves bindings). |
| `C_EUSQL_CLEAR_BINDINGS` | — | C shim binding: `int eusql_clear_bindings(eusql_stmt_t stmt)` — resets all bound parameters to SQL NULL. |
| `C_EUSQL_FINALIZE` | — | C shim binding: `int eusql_finalize(eusql_stmt_t stmt)` — frees prepared statement resources. |
| `C_EUSQL_BIND_NULL` | — | C shim binding: `int eusql_bind_null(eusql_stmt_t stmt, int index)` — binds SQL NULL at 1-based `index`. |
| `C_EUSQL_BIND_INT64` | — | C shim binding: `int eusql_bind_int64(eusql_stmt_t stmt, int index, int64_t val)` — binds signed 64-bit integer. |
| `C_EUSQL_BIND_DOUBLE` | — | C shim binding: `int eusql_bind_double(eusql_stmt_t stmt, int index, double val)` — binds IEEE-754 double. |
| `C_EUSQL_BIND_TEXT` | — | C shim binding: `int eusql_bind_text(eusql_stmt_t stmt, int index, const char *txt, int len)` — binds UTF-8 text (copied via `SQLITE_TRANSIENT`). |
| `C_EUSQL_BIND_BLOB` | — | C shim binding: `int eusql_bind_blob(eusql_stmt_t stmt, int index, const void *data, int len)` — binds raw binary bytes (copied via `SQLITE_TRANSIENT`). |
| `C_EUSQL_STEP` | — | C shim binding: `int eusql_step(eusql_stmt_t stmt)` — advances statement execution (`EUSQL_ROW`/`EUSQL_DONE`). |
| `C_EUSQL_COL_COUNT` | — | C shim binding: `int eusql_col_count(eusql_stmt_t stmt)` — returns number of result columns. |
| `C_EUSQL_COL_NAME` | — | C shim binding: `const char *eusql_col_name(eusql_stmt_t stmt, int col)` — returns 0-based column name string. |
| `C_EUSQL_COL_TYPE` | — | C shim binding: `int eusql_col_type(eusql_stmt_t stmt, int col)` — returns fundamental column datatype (`EUSQL_TYPE_*`). |
| `C_EUSQL_COL_INT64` | — | C shim binding: `int64_t eusql_col_int64(eusql_stmt_t stmt, int col)` — reads column as signed 64-bit integer. |
| `C_EUSQL_COL_DOUBLE` | — | C shim binding: `double eusql_col_double(eusql_stmt_t stmt, int col)` — reads column as IEEE-754 double. |
| `C_EUSQL_COL_TEXT` | — | C shim binding: `const char *eusql_col_text(eusql_stmt_t stmt, int col)` — returns pointer to UTF-8 column bytes. |
| `C_EUSQL_COL_BLOB` | — | C shim binding: `const void *eusql_col_blob(eusql_stmt_t stmt, int col)` — returns pointer to raw binary column bytes. |
| `C_EUSQL_COL_BYTES` | — | C shim binding: `int eusql_col_bytes(eusql_stmt_t stmt, int col)` — returns byte length of text or blob column. |

### Routines

#### `load_ext_library`

```euphoria
public function load_ext_library(sequence candidates, sequence display_name)
```

Locate and open a shared library using the canonical zero-config Bundle search order
(`<eu_root>/lib/`, `$EUDIR/lib/`, `./lib/`, then OS standard loader fallback).
Thread-safety note: never calls `SetDllDirectoryW`.

Parameters:
- `candidates`: sequence of library filenames to try (e.g. `{"libeusqlite.so", "libeusqlite.so.0"}`).
- `display_name`: human-readable extension name for diagnostics.

Returns:
Non-zero shared library handle from `open_dll()`, or `0` if none of the candidates could be loaded.

#### `c_sym`

```euphoria
public function c_sym(sequence name)
```

Apply the `'+'` `cdecl` symbol prefix automatically on Windows 32-bit builds (`[EINS-002]`).

Parameters:
- `name`: bare C export name (e.g. `"eusql_open"`).

Returns:
`"+" & name` on Windows 32-bit, or `name` unchanged on all other platforms.

#### `get_eusqlite_dll`

```euphoria
public function get_eusqlite_dll()
```

Lazily load and return the native `eu-sqlite` shared library handle.
Aborts with an error message on `stderr` if the library cannot be found.

Returns:
Non-zero shared library handle (`libeusqlite.so` on Linux, `eusqlite.dll` on Windows).

#### `eusqlite_bind_func`

```euphoria
public function eusqlite_bind_func(sequence name, sequence args, atom ret)
```

Bind a C function exported by `eusqlite` using portable `cdecl` naming.

Parameters:
- `name`: C export symbol name (without `'+'` prefix).
- `args`: sequence of `std/dll.e` parameter type constants.
- `ret`: `std/dll.e` return type constant.

Returns:
Integer C routine ID suitable for `c_func()`.

#### `eusqlite_bind_proc`

```euphoria
public function eusqlite_bind_proc(sequence name, sequence args)
```

Bind a C procedure (void function) exported by `eusqlite` using portable `cdecl` naming.

Parameters:
- `name`: C export symbol name (without `'+'` prefix).
- `args`: sequence of `std/dll.e` parameter type constants.

Returns:
Integer C routine ID suitable for `c_proc()`.
