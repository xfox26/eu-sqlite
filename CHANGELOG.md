# Changelog

All notable changes to **eu-sqlite** are documented in this file.

## [Unreleased]

### Added
- Phase 1: `c_src/CMakeLists.txt` pinning official SQLite `3.55.0` amalgamation (`SHA3-256: d1ae05ff834bde94ce8d795034d3727ea12fae09711b96703539ba580b824214`, `SHA-256: c3408626159420e3096ff78825648787eb92e3e1250ecbae1ea096cfeb1fd782`) with `-DSQLITE_THREADSAFE=1`, `-DSQLITE_ENABLE_FTS5`, `-DSQLITE_ENABLE_RTREE`, `-DSQLITE_ENABLE_MATH_FUNCTIONS`, `-DSQLITE_ENABLE_DBSTAT_VTAB`, `-DSQLITE_DEFAULT_WAL_SYNCHRONOUS=1`, `-DSQLITE_DEFAULT_FOREIGN_KEYS=1`, and `-DSQLITE_DQS=0`.
- Phase 1: minimal flat C shim (`c_src/eusqlite.h`, `c_src/eusqlite.c`) with hidden SQLite symbol visibility, `_Thread_local` error buffer, and `c_src/test_smoke.c` covering `:memory:`, WAL on disk, FTS5, JSON/JSONB, math functions, R-Tree, `dbstat`, default foreign keys, int64, UTF-8/emoji, BLOB with `\0`, and `NULL`.
- Initial workspace scaffold matching `SPEC_BUNDLE.md` layout (`c_src/`, `include/ext/sqlite/`, `demo/ext/sqlite/`, `docs/ext/sqlite/`, `tests/`, `.github/workflows/`, `lib/`).
- Project configuration (`eu.cfg`, `LICENSE`, `THIRD_PARTY_NOTICES.txt`, `.gitignore`, `AGENTS.md`, `README.md`).

### Changed
- Updated `THIRD_PARTY_NOTICES.txt` with pinned SQLite `3.55.0` URL and SHA3-256/SHA-256 checksums.
