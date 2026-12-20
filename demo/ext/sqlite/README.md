# eu-sqlite Demos

Progressive runnable examples demonstrating the two-layer **eu-sqlite** API on Threaded Euphoria.

## Running from a local clone

Ensure `lib/libeusqlite.so` (Linux) or `lib/eusqlite.dll` (Windows) exists in the repo root (or in `<eu_root>/lib/` when installed via the Bundle), then run:

```bash
eui -batch demo/ext/sqlite/01_basic_crud.ex
eui -batch demo/ext/sqlite/02_fts5_and_json.ex
eui -batch demo/ext/sqlite/03_wal_parallel_readers_and_writer.ex
eui -batch demo/ext/sqlite/04_online_backup_and_cancel.ex
```

## Examples

1. **`01_basic_crud.ex`** — Layer 1 simple API: `:memory:` database, parameterized `db_exec`, `db_query`, `db_query_one`, `db_scalar`, `SQL_NULL` / `is_sql_null`, and `db_transaction` with automatic rollback via `std/try.e`.
2. **`02_fts5_and_json.ex`** — Built-in SQLite extensions: FTS5 full-text search, `JSON`/`JSONB`, math functions (`sqrt`, `pi`), R-Tree spatial queries, and `dbstat` inspection.
3. **`03_wal_parallel_readers_and_writer.ex`** — WAL concurrency using `sqlite_threaded`: dedicated Writer Actor with bounded-buffer backpressure and group commits paired with a parallel read-only Read Pool.
4. **`04_online_backup_and_cancel.ex`** — Live online backup (`db_backup`) while a database is open in WAL mode, plus safe cross-thread query cancellation via `db_interrupt`.
