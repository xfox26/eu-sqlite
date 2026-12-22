# eu-sqlite — Threading & Concurrency Guide

## Thread-Safety Contract

- **SQLite threading mode:** compiled with `-DSQLITE_THREADSAFE=1` and opened with `SQLITE_OPEN_FULLMUTEX` (Serialized mode). First-time `sqlite3_initialize()` is guarded with `pthread_once` (POSIX) / `InitOnceExecuteOnce` (Windows) so concurrent `db_open()` calls across threads are race-free.
- **Error reporting (`[RISK-042]`):** `db_errcode()` / `db_errmsg()` and `stmt_errcode()` / `stmt_errmsg()` read from a per-thread 512-byte buffer (`_Thread_local` on POSIX/Linux; native Win32 `TlsAlloc`/`TlsGetValue`/`TlsSetValue` + `DllMain(DLL_THREAD_DETACH)` on Windows — zero `libwinpthread-1.dll` dependency on any MinGW toolchain, `[EINS-013]`). Messages remain valid even after `db_close()`.
- **Database handles:** SQLite serializes calls on a single handle, so cross-thread `db_interrupt(db)` and `db_transaction(db, rid, args)` (via `std/try.e`) are safe. However, **do not share one prepared statement handle (`stmt`) across threads** — prepare statements on the owning thread.
- **Pure sequences across threads:** `SQL_NULL`, `sql_blob(bytes)`, `stmt_row_pairs()`, Writer Actor handles, and Read Pool handles are plain Euphoria sequences with zero `std/map.e` handle collision risk.
- **Shared library loading:** `loader.e` resolves `<eu_root>/lib/`, `$EUDIR/lib/`, and `./lib/` without ever calling `SetDllDirectoryW`.

## Recommended Patterns with `std/thread.e`

### 1. Writer Actor (Single Writer, Batched Group Commits, Backpressure)

SQLite allows one writer at a time per database file. `db_writer_start()` spawns a dedicated writer thread reading from a **bounded channel** (`queue_cap`, default `256`) so bursty producers experience backpressure instead of exhausting RAM (`[RISK-041]`).

```euphoria
include ext/sqlite/sqlite.e
include ext/sqlite/sqlite_threaded.e

sequence writer = db_writer_start("app.db", {{"queue_cap", 256}, {"batch_size", 64}, {"batch_ms", 10}})
integer _ = db_writer_exec(writer, "INSERT INTO events (msg) VALUES (?1)", {"started"})
sequence res = db_writer_exec_sync(writer, "INSERT INTO events (msg) VALUES (?1)", {"ready"})
atom total = db_writer_stop(writer) -- drains and commits all buffered writes
```

### 2. Parallel WAL Read Pool

In WAL mode, readers do not block the writer and do not block each other. `db_read_pool_create()` gives each worker thread its own independent read-only connection:

```euphoria
sequence pool = db_read_pool_create("app.db", 4)
sequence batch = db_pool_map_queries(pool, {
    {"SELECT count(*) FROM events", {}},
    {"SELECT msg FROM events ORDER BY id DESC LIMIT 1", {}}
})
db_read_pool_shutdown(pool)
```

`db_pool_map_queries()` multiplexes `chan_select({{SELECT_SEND, ...}, {SELECT_RECV, ...}})` internally so it never deadlocks even when `length(queries) > queue_cap`.

### 3. Online Backup & Cancellation

- Use `db_backup(db, "backup.db")` (or `db_backup_db(src_db, dest_db)`) while WAL readers and writers remain active.
- Call `db_interrupt(db)` from another OS thread (e.g., on timeout or `cancel_token` trigger) to abort long-running queries with `EUSQL_INTERRUPT`.

## Platform Notes

- **Linux (`linux-x64`, `linux-x86`, `linux-arm64`, `linux-arm`):** `libeusqlite.so` links only against `libc` and `libm`. Verified race-free under TSan (`setarch x86_64 -R`) and leak-free under ASan/UBSan/LSan.
- **Windows (`windows-x64`, `windows-x86`):** `eusqlite.dll` links with `-static-libgcc -Wl,--kill-at` (depends only on `KERNEL32.dll` and `msvcrt.dll`). On 32-bit Windows, `loader.e` automatically prepends `'+'` for `cdecl` exports (`[EINS-002]`).
- **WSL2 interop note (`[RISK-043]`):** Windows `.exe` binaries opening on-disk SQLite WAL files over `\\wsl.localhost\...` (9P) fail with `SQLITE_BUSY` because 9P lacks Win32 byte-range locking. Run Windows on-disk WAL tests from a real NTFS directory (e.g., `/mnt/c/Users/Public/...`).
