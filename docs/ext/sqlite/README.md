# eu-sqlite

Embedded relational database extension for **Threaded Euphoria**, built on the official **SQLite 3.55.0** amalgamation (Public Domain) with zero external runtime dependencies.

## Highlights

- **Single self-contained binary** (`lib/libeusqlite.so` on Linux, `lib/eusqlite.dll` on Windows with `-static-libgcc` and native Win32 TLS — zero `libgcc`/`libwinpthread` dependencies).
- **Modern SQLite flags enabled:** `WAL`, `FTS5`, `R-Tree`, `JSON/JSONB`, math functions, `dbstat` virtual table, `foreign_keys=ON`, `SQLITE_THREADSAFE=1` (Serialized), and `SQLITE_DQS=0`.
- **Safe defaults on disk:** automatically enables `PRAGMA journal_mode=WAL`, `PRAGMA busy_timeout=5000`, and `PRAGMA foreign_keys=ON` (all configurable via `opts`).
- **Explicit types & error safety:** `SQL_NULL` sentinel with `is_sql_null(x)`, `sql_blob(bytes)` for binary data containing `0x00`, and per-thread error snapshots (`db_errcode()` / `db_errmsg()`).

## API Layers (Progressive Disclosure)

`eu-sqlite` follows the Threaded Euphoria 2-layer design so simple scripts stay short while advanced and concurrent workloads have full control:

| Layer | Include | Namespace | Purpose & Key Symbols |
| :--- | :--- | :--- | :--- |
| **Layer 1 — Simple** | `include ext/sqlite/sqlite.e` | `sqlite` | Everyday CRUD, transactions, backup, and cancel with sensible WAL defaults: `db_open`, `db_exec`, `db_query`, `db_query_one`, `db_scalar`, `db_transaction`, `db_backup`, `db_interrupt`, `db_close`. Automatically re-exports `stmt.e` and `EUSQL_*` constants. |
| **Layer 2 — Complete (Statements & Types)** | `include ext/sqlite/stmt.e` *(or via `sqlite.e`)* | `sqlite_stmt` | Reusable compiled statements and explicit SQL value sentinels: `stmt_prepare`, `stmt_bind`, `stmt_bind_all`, `stmt_step`, `stmt_reset`, `stmt_clear_bindings`, `stmt_columns`, `stmt_row`, `stmt_row_pairs`, `stmt_query_all`, `stmt_finalize`, `SQL_NULL`, `is_sql_null`, `sql_blob`, `is_sql_blob`, `blob_bytes`. |
| **Layer 2 — Threaded (Concurrent WAL)** | `include ext/sqlite/sqlite_threaded.e` | `sqlite_threaded` | `std/thread.e` concurrency helpers: **Writer Actor** with bounded-queue backpressure and group-commit batching (`db_writer_start`, `db_writer_exec`, `db_writer_try_exec`, `db_writer_exec_sync`, `db_writer_flush`, `db_writer_stop`) and **Parallel WAL Read Pool** (`db_read_pool_create`, `db_pool_query`, `db_pool_map_queries`, `db_read_pool_shutdown`). |
| **Low-Level FFI Loader & Constants** | `include ext/sqlite/loader.e` *(internal; re-exported via `sqlite.e`)* | `eusqlite_loader` | Zero-config DLL/`.so` loader (`eusqlite_dll`, `get_eusqlite_dll`), portable types (`EU_C_PTR`, `EU_C_INT64`), status/type/open constants (`EUSQL_*`), and all 30 raw C shim routine IDs (`C_EUSQL_*`). |

## Quick Start

```euphoria
include ext/sqlite/sqlite.e

atom db = db_open(":memory:")
integer _ = db_exec(db, "CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)")
_ = db_exec(db, "INSERT INTO users (name) VALUES (?1)", {"Alice"})
sequence rows = db_query(db, "SELECT id, name FROM users")
-- rows is {{1, "Alice"}}
_ = db_close(db)
```

## Documentation

- [API Reference](./API.md) — Auto-generated reference grouped by layer:
  - [`sqlite.e`](./API.md#sqlitee) — Layer 1 (Simple API)
  - [`stmt.e`](./API.md#stmte) — Layer 2 (Prepared Statements & Sentinels)
  - [`sqlite_threaded.e`](./API.md#sqlite_threadede) — Layer 2 (Writer Actor & WAL Read Pool)
  - [`loader.e`](./API.md#loadere) — Low-Level FFI Loader, Constants & Variables
- [Threading & Concurrency Guide](./THREADING.md) — Writer Actor, WAL Read Pool, and thread-safety contract
- [Demos](../../../demo/ext/sqlite/README.md) — Progressive runnable examples
