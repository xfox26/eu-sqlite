# eu-sqlite

Embedded relational database extension for **Threaded Euphoria**, built on the official **SQLite 3.x** amalgamation (Public Domain) with zero external runtime dependencies.

> **Status:** Phase 2 complete (flat C shim with 30 exports verified on `linux-x64` Release/ASan/TSan, `windows-x64`, `windows-x86`, and `linux-x86`). Phase 3 pending.

Planned features:
- Single self-contained shared library (`libeusqlite.so` / `eusqlite.dll`) with WAL, FTS5, R-Tree, math functions, `dbstat`, and foreign keys enabled by default.
- Idiomatic 2-layer Euphoria API (`db_open`, `db_exec`, `db_query`, `db_query_one`, `db_scalar`, `db_transaction`, `is_sql_null`, `db_close` + `stmt.e` and `sqlite_threaded.e`).
- WAL concurrent read pool + bounded-backpressure Writer Actor + online backup.
- Multi-platform releases for `linux-x64`, `linux-x86`, `linux-arm64`, `linux-arm`, `windows-x64`, and `windows-x86`.
