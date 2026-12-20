# eu-sqlite

Embedded relational database extension for **Threaded Euphoria**, built on the official **SQLite 3.x** amalgamation (Public Domain) with zero external runtime dependencies.

> **Status:** Phase 4 complete (4 demos and 3 test suites passing 171/171 across Linux `eui`/`euc`, Windows x64, Windows x86/WOW64, plus C ASan/UBSan/LSan and TSan clean). Phase 5 pending.

Planned features:
- Single self-contained shared library (`libeusqlite.so` / `eusqlite.dll`) with WAL, FTS5, R-Tree, math functions, `dbstat`, and foreign keys enabled by default.
- Idiomatic 2-layer Euphoria API (`db_open`, `db_exec`, `db_query`, `db_query_one`, `db_scalar`, `db_transaction`, `is_sql_null`, `db_close` + `stmt.e` and `sqlite_threaded.e`).
- WAL concurrent read pool + bounded-backpressure Writer Actor + online backup.
- Multi-platform releases for `linux-x64`, `linux-x86`, `linux-arm64`, `linux-arm`, `windows-x64`, and `windows-x86`.
