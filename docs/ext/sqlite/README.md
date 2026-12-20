# eu-sqlite

Embedded relational database extension for **Threaded Euphoria**, built on the official **SQLite 3.55.0** amalgamation (Public Domain) with zero external runtime dependencies.

## Highlights

- **Single self-contained binary** (`lib/libeusqlite.so` on Linux, `lib/eusqlite.dll` on Windows with `-static-libgcc`).
- **Modern SQLite flags enabled:** `WAL`, `FTS5`, `R-Tree`, `JSON/JSONB`, math functions, `dbstat` virtual table, `foreign_keys=ON`, `SQLITE_THREADSAFE=1` (Serialized), and `SQLITE_DQS=0`.
- **Two-layer Euphoria API:** simple `db_*` entry points in `ext/sqlite/sqlite.e`, plus prepared statements (`stmt.e`) and `std/thread.e` concurrency helpers (`sqlite_threaded.e`).
- **Safe defaults on disk:** automatically enables `PRAGMA journal_mode=WAL`, `PRAGMA busy_timeout=5000`, and `PRAGMA foreign_keys=ON` (all configurable via `opts`).
- **Explicit types & error safety:** `SQL_NULL` sentinel with `is_sql_null(x)`, `sql_blob(bytes)` for binary data containing `0x00`, and `_Thread_local` error snapshots (`db_errcode()` / `db_errmsg()`).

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

- [API Reference](./API.md) — Auto-generated reference for `loader.e`, `sqlite.e`, `sqlite_threaded.e`, and `stmt.e`
- [Threading & Concurrency Guide](./THREADING.md) — Writer Actor, WAL Read Pool, and thread-safety contract
- [Demos](../../../demo/ext/sqlite/README.md) — Progressive runnable examples (Phase 4)
