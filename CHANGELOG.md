# Changelog

All notable changes to **eu-sqlite** are documented in this file.

## [0.1.3] - 2026-12-25

### Changed
- Refactored library, demos, tests, and docs to call functions directly without dummy return-discard assignments (`integer _ =`, `_ =`, `sequence _ =`).

## [0.1.2] - 2026-12-21

### Fixed
- Documentation: fixed broken `## Modules` anchors in `docs/ext/sqlite/API.md` (via updated `gen_ext_docs.py`), documented all 30 `C_EUSQL_*` bindings individually, documented `eusqlite_dll` variable, deduplicated `EU_C_PTR`/`EU_PTR_BYTES` across `BITS64`/`BITS32`, added full `Parameters:`/`Returns:` to `loader.e` routines, and added explicit API layer guides (Layer 1 Simple, Layer 2 Complete/Statements, Layer 2 Threaded, Low-Level FFI Loader) in `docs/ext/sqlite/README.md`, `README.md`, and `API.md`.

## [0.1.0] - 2026-12-19

### Added
- Phase 5: GitHub Actions workflows (`.github/workflows/ci.yml` for Linux x64 `eui`/`euc`/ASan/TSan + Windows x64, and `.github/workflows/release.yml` building all 6 canonical Bundle targets with `docs/ext/sqlite/` and `SHA256SUMS.txt`).
- Phase 5: final English `README.md` with badges, 5-line quickstart, WAL concurrency snippet, platform matrix, Bundle install guide, and build instructions.
- Phase 4: 4 progressive demos in `demo/ext/sqlite/` (`01_basic_crud.ex`, `02_fts5_and_json.ex`, `03_wal_parallel_readers_and_writer.ex`, `04_online_backup_and_cancel.ex`) plus `demo/ext/sqlite/README.md` (English).
- Phase 4: 3 test suites in `tests/` (`t_sqlite_core.e` — 85 checks, `t_sqlite_types.e` — 53 checks, `t_sqlite_threaded.e` — 33 checks; 171 total) verified across Linux x64 (`eui` and `euc`), Windows x64 (`eui.exe` on NTFS), and Windows x86 (`eui.exe` WOW64 on NTFS), plus C ASan/UBSan/LSan and TSan `2/2` clean.
- Phase 3: `include/ext/sqlite/loader.e` (adapted from `LOADER_TEMPLATE.e`, no `SetDllDirectoryW`, `object env_eudir`, cross-arch `EU_C_INT64`/`EU_C_PTR`, Windows 32-bit `'+'` `cdecl` helper, all 30 C shim bindings and constants).
- Phase 3: `include/ext/sqlite/stmt.e` (Layer 2 prepared statement reuse, `SQL_NULL` / `is_sql_null(x)`, `sql_blob(bytes)` / `is_sql_blob(x)` / `blob_bytes(x)`, smart binding, `stmt_columns`, `stmt_row`, `stmt_row_pairs`, `stmt_query_all`, `stmt_errcode`/`stmt_errmsg`).
- Phase 3: `include/ext/sqlite/sqlite.e` (Layer 1 API: `db_open` with disk WAL/`busy_timeout=5000`/`foreign_keys=ON` defaults, `db_close`, `db_exec`, `db_query`, `db_query_one`, `db_scalar`, `db_begin`/`db_commit`/`db_rollback`, `db_transaction` via `std/try.e`, `db_last_insert_rowid`, `db_changes`, `db_busy_timeout`, `db_interrupt`, `db_backup`, `db_backup_db`, `db_version`, `db_errcode`, `db_errmsg`).
- Phase 3: `include/ext/sqlite/sqlite_threaded.e` (namespace `sqlite_threaded`: Writer Actor with bounded-buffer backpressure `[RISK-041]` and group-commit batching, plus parallel WAL Read Pool with deadlock-free `db_pool_map_queries()` via `chan_select`).
- Phase 3: unified Bundle documentation in `docs/ext/sqlite/{README,API,THREADING}.md` (53 routines, 57 constants, 0 missing docstrings; verified with `gen_ext_docs.py` and `build_bundle_docs.py`).
- Phase 2: expanded flat C shim (`c_src/eusqlite.h`, `c_src/eusqlite.c`) to 30 `EUSQLITE_API` exports: added `eusql_last_insert_rowid`, `eusql_changes`, `eusql_busy_timeout`, `eusql_interrupt`, `eusql_backup`, `eusql_backup_db`, `eusql_clear_bindings`, and `eusql_col_name`, plus `EUSQL_LOCKED`, `EUSQL_INTERRUPT`, `EUSQL_OPEN_READWRITE`, `EUSQL_OPEN_CREATE`, and `EUSQL_OPEN_MEMORY` constants.
- Phase 2: `c_src/test_threads.c` testing `_Thread_local` error isolation across 4 threads, cross-thread `eusql_interrupt()`, and concurrent WAL writer + 3 readers + mid-write online backup.
- Phase 2: expanded `c_src/test_smoke.c` to cover `last_insert_rowid`, `changes`, `busy_timeout`, `clear_bindings`, `col_name`, `INT64_MIN`/`INT64_MAX`, empty text/blob vs `NULL`, negative blob len rejection, and handle/file online backup.
- Phase 1: `c_src/CMakeLists.txt` pinning official SQLite `3.55.0` amalgamation (`SHA3-256: d1ae05ff834bde94ce8d795034d3727ea12fae09711b96703539ba580b824214`, `SHA-256: c3408626159420e3096ff78825648787eb92e3e1250ecbae1ea096cfeb1fd782`) with `-DSQLITE_THREADSAFE=1`, `-DSQLITE_ENABLE_FTS5`, `-DSQLITE_ENABLE_RTREE`, `-DSQLITE_ENABLE_MATH_FUNCTIONS`, `-DSQLITE_ENABLE_DBSTAT_VTAB`, `-DSQLITE_DEFAULT_WAL_SYNCHRONOUS=1`, `-DSQLITE_DEFAULT_FOREIGN_KEYS=1`, and `-DSQLITE_DQS=0`.
- Phase 1: minimal flat C shim (`c_src/eusqlite.h`, `c_src/eusqlite.c`) with hidden SQLite symbol visibility, `_Thread_local` error buffer, and `c_src/test_smoke.c` covering `:memory:`, WAL on disk, FTS5, JSON/JSONB, math functions, R-Tree, `dbstat`, default foreign keys, int64, UTF-8/emoji, BLOB with `\0`, and `NULL`.
- Initial workspace scaffold matching `SPEC_BUNDLE.md` layout (`c_src/`, `include/ext/sqlite/`, `demo/ext/sqlite/`, `docs/ext/sqlite/`, `tests/`, `.github/workflows/`, `lib/`).
- Project configuration (`eu.cfg`, `LICENSE`, `THIRD_PARTY_NOTICES.txt`, `.gitignore`, `AGENTS.md`, `README.md`).

### Fixed
- Phase 5 (CI): replaced `_Thread_local` on `_WIN32` with native Win32 TLS (`TlsAlloc`/`TlsGetValue`/`TlsSetValue` + `DllMain(DLL_THREAD_DETACH)`) so MinGW `posix` toolchains (GitHub `windows-latest` GCC 15.2.0) produce `eusqlite.dll` without pulling in `libwinpthread-1.dll` via `emutls`.
- Phase 2: guarded first-time `sqlite3_initialize()` with `pthread_once` (POSIX) / `InitOnceExecuteOnce` (Windows) inside `eusql_open()` after TSan caught a concurrent init data race in `sqlite3MutexInit`/`sqlite3Config`.
- Phase 2: `eusql_bind_text(stmt, idx, NULL, 0)` now binds an empty string `""` (matching `eusql_bind_blob` length-0 semantics) while `len != 0` binds `SQL NULL`.

### Changed
- Updated `THIRD_PARTY_NOTICES.txt` with pinned SQLite `3.55.0` URL and SHA3-256/SHA-256 checksums.
