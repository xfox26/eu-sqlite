# Changelog

All notable changes to **eu-sqlite** are documented in this file.

## [Unreleased]

### Added
- Phase 2: expanded flat C shim (`c_src/eusqlite.h`, `c_src/eusqlite.c`) to 30 `EUSQLITE_API` exports: added `eusql_last_insert_rowid`, `eusql_changes`, `eusql_busy_timeout`, `eusql_interrupt`, `eusql_backup`, `eusql_backup_db`, `eusql_clear_bindings`, and `eusql_col_name`, plus `EUSQL_LOCKED`, `EUSQL_INTERRUPT`, `EUSQL_OPEN_READWRITE`, `EUSQL_OPEN_CREATE`, and `EUSQL_OPEN_MEMORY` constants.
- Phase 2: `c_src/test_threads.c` testing `_Thread_local` error isolation across 4 threads, cross-thread `eusql_interrupt()`, and concurrent WAL writer + 3 readers + mid-write online backup.
- Phase 2: expanded `c_src/test_smoke.c` to cover `last_insert_rowid`, `changes`, `busy_timeout`, `clear_bindings`, `col_name`, `INT64_MIN`/`INT64_MAX`, empty text/blob vs `NULL`, negative blob len rejection, and handle/file online backup.
- Phase 1: `c_src/CMakeLists.txt` pinning official SQLite `3.55.0` amalgamation (`SHA3-256: d1ae05ff834bde94ce8d795034d3727ea12fae09711b96703539ba580b824214`, `SHA-256: c3408626159420e3096ff78825648787eb92e3e1250ecbae1ea096cfeb1fd782`) with `-DSQLITE_THREADSAFE=1`, `-DSQLITE_ENABLE_FTS5`, `-DSQLITE_ENABLE_RTREE`, `-DSQLITE_ENABLE_MATH_FUNCTIONS`, `-DSQLITE_ENABLE_DBSTAT_VTAB`, `-DSQLITE_DEFAULT_WAL_SYNCHRONOUS=1`, `-DSQLITE_DEFAULT_FOREIGN_KEYS=1`, and `-DSQLITE_DQS=0`.
- Phase 1: minimal flat C shim (`c_src/eusqlite.h`, `c_src/eusqlite.c`) with hidden SQLite symbol visibility, `_Thread_local` error buffer, and `c_src/test_smoke.c` covering `:memory:`, WAL on disk, FTS5, JSON/JSONB, math functions, R-Tree, `dbstat`, default foreign keys, int64, UTF-8/emoji, BLOB with `\0`, and `NULL`.
- Initial workspace scaffold matching `SPEC_BUNDLE.md` layout (`c_src/`, `include/ext/sqlite/`, `demo/ext/sqlite/`, `docs/ext/sqlite/`, `tests/`, `.github/workflows/`, `lib/`).
- Project configuration (`eu.cfg`, `LICENSE`, `THIRD_PARTY_NOTICES.txt`, `.gitignore`, `AGENTS.md`, `README.md`).

### Fixed
- Phase 2: guarded first-time `sqlite3_initialize()` with `pthread_once` (POSIX) / `InitOnceExecuteOnce` (Windows) inside `eusql_open()` after TSan caught a concurrent init data race in `sqlite3MutexInit`/`sqlite3Config`.
- Phase 2: `eusql_bind_text(stmt, idx, NULL, 0)` now binds an empty string `""` (matching `eusql_bind_blob` length-0 semantics) while `len != 0` binds `SQL NULL`.

### Changed
- Updated `THIRD_PARTY_NOTICES.txt` with pinned SQLite `3.55.0` URL and SHA3-256/SHA-256 checksums.
