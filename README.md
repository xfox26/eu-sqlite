# eu-sqlite

[![CI](https://github.com/xfox26/eu-sqlite/actions/workflows/ci.yml/badge.svg)](https://github.com/xfox26/eu-sqlite/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/xfox26/eu-sqlite?include_prereleases)](https://github.com/xfox26/eu-sqlite/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

Self-contained, multithread-safe embedded relational database extension for [Threaded Euphoria](https://github.com/xfox26/threaded_euphoria), powered by the official **SQLite `3.55.0`** amalgamation (Public Domain) with zero external runtime dependencies.

## Features

- **Single self-contained binary:** `libeusqlite.so` (Linux, `libc` + `libm` only) / `eusqlite.dll` (Windows, `-static-libgcc`, `KERNEL32.dll` + `msvcrt.dll` only).
- **Clean flat C ABI:** 30 exported `eusql_*` symbols (zero leaked `sqlite3_*` symbols), no double pointers across FFI, `pthread_once` / `InitOnceExecuteOnce` init guard (TSan-verified race-free), and `_Thread_local` error snapshots.
- **Modern SQLite flags enabled:** `SQLITE_THREADSAFE=1` (Serialized), `FTS5`, `R-Tree`, `JSON`/`JSONB`, math functions, `dbstat` virtual table, `WAL`, `foreign_keys=ON`, and `SQLITE_DQS=0`.
- **Two-layer "Euphoria style" API:**
  - **Layer 1 (`ext/sqlite/sqlite.e`):** `db_open`, `db_exec`, `db_query`, `db_query_one`, `db_scalar`, `db_transaction` (with automatic rollback via `std/try.e`), `is_sql_null`, `sql_blob`, `db_backup`, `db_interrupt`, `db_close`.
  - **Layer 2 (`stmt.e` & `sqlite_threaded.e`):** reusable prepared statements, a dedicated **Writer Actor** with bounded-buffer backpressure and group commits, and a **parallel WAL Read Pool** with deadlock-free `db_pool_map_queries()`.
- **Safe defaults on disk:** automatically enables `PRAGMA journal_mode=WAL`, `PRAGMA busy_timeout=5000`, and `PRAGMA foreign_keys=ON` (all configurable via `opts`).

## API Layers

| Layer | Include | Namespace | What It Provides |
| :--- | :--- | :--- | :--- |
| **Layer 1 — Simple** | `ext/sqlite/sqlite.e` | `sqlite` | `db_open`, `db_exec`, `db_query`, `db_query_one`, `db_scalar`, `db_transaction`, `db_backup`, `db_interrupt`, `db_close` (re-exports `stmt.e` & `EUSQL_*`) |
| **Layer 2 — Complete** | `ext/sqlite/stmt.e` | `sqlite_stmt` | Reusable prepared statements (`stmt_*`), `SQL_NULL` / `is_sql_null`, `sql_blob` / `blob_bytes`, `stmt_columns`, `stmt_row_pairs` |
| **Layer 2 — Threaded** | `ext/sqlite/sqlite_threaded.e` | `sqlite_threaded` | Bounded-backpressure **Writer Actor** (`db_writer_*`) and **Parallel WAL Read Pool** (`db_read_pool_*`, `db_pool_query`, `db_pool_map_queries`) |
| **Low-Level FFI** | `ext/sqlite/loader.e` | `eusqlite_loader` | Zero-config loader (`eusqlite_dll`), `EUSQL_*` constants, portable C types (`EU_C_PTR`, `EU_C_INT64`), and 30 `C_EUSQL_*` bindings |

## Quick Start (5 Lines)

```euphoria
include ext/sqlite/sqlite.e

atom db = db_open(":memory:")
integer _ = db_exec(db, "CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT); INSERT INTO users (name) VALUES (?1)", {"Alice"})
sequence rows = db_query(db, "SELECT id, name FROM users") -- {{1, "Alice"}}
_ = db_close(db)
```

### WAL Writer Actor + Parallel Read Pool

```euphoria
include ext/sqlite/sqlite.e
include ext/sqlite/sqlite_threaded.e

sequence writer = db_writer_start("app.db", {{"queue_cap", 256}, {"batch_size", 64}, {"batch_ms", 10}})
integer _ = db_writer_exec(writer, "INSERT INTO events (msg) VALUES (?1)", {"started"})
sequence ack = db_writer_exec_sync(writer, "INSERT INTO events (msg) VALUES (?1)", {"ready"})

sequence pool = db_read_pool_create("app.db", 4)
sequence res = db_pool_query(pool, "SELECT count(*) FROM events")
atom total = db_writer_stop(writer)
db_read_pool_shutdown(pool)
```

## Supported Platforms (6 Canonical Targets)

| Platform | OS | Arch | Archive |
| :--- | :--- | :--- | :--- |
| `linux-x64` | Linux | x86_64 | `eu-sqlite-<tag>-linux-x64.tar.gz` |
| `linux-x86` | Linux | i686 | `eu-sqlite-<tag>-linux-x86.tar.gz` |
| `linux-arm64` | Linux | aarch64 | `eu-sqlite-<tag>-linux-arm64.tar.gz` |
| `linux-arm` | Linux | armv7l (hf) | `eu-sqlite-<tag>-linux-arm.tar.gz` |
| `windows-x64` | Windows | x86_64 | `eu-sqlite-<tag>-windows-x64.zip` |
| `windows-x86` | Windows | i686 | `eu-sqlite-<tag>-windows-x86.zip` |

## Installation (Bundle)

Download the archive matching your platform from [GitHub Releases](https://github.com/xfox26/eu-sqlite/releases), verify against `SHA256SUMS.txt`, and extract directly over your Threaded Euphoria root directory:

```bash
tar -xzf eu-sqlite-v0.1.0-linux-x64.tar.gz -C /path/to/threaded-euphoria/
```

Archive layout:
- `lib/` — `libeusqlite.so` (Linux) / `eusqlite.dll` (Windows)
- `include/ext/sqlite/` — `sqlite.e`, `stmt.e`, `sqlite_threaded.e`, `loader.e`
- `demo/ext/sqlite/` — 4 progressive examples + `README.md`
- `docs/ext/sqlite/` — `README.md`, `API.md` (auto-generated), `THREADING.md`
- `THIRD_PARTY_NOTICES.txt`

The loader automatically locates the native library in `<eu_root>/lib/`, `$EUDIR/lib/`, `./lib/`, or the OS search path — no `PATH` edits or `SetDllDirectoryW` required.

## Documentation

- [Extension Overview](docs/ext/sqlite/README.md)
- [API Reference](docs/ext/sqlite/API.md) — Complete reference grouped by layer (`sqlite.e`, `stmt.e`, `sqlite_threaded.e`, `loader.e`)
- [Threading & Concurrency Guide](docs/ext/sqlite/THREADING.md) — Writer Actor, WAL Read Pool, and platform notes
- [Demos](demo/ext/sqlite/README.md)

## Building from Source

Requires CMake >= 3.16, a C99/C11 compiler, and Ninja (or Make). SQLite `3.55.0` is downloaded and SHA3-256 verified automatically (pass `-DEUSQLITE_SQLITE_DIR=/path/to/sqlite-amalgamation-3550000` for offline builds).

```bash
# Release + C tests (smoke + concurrent WAL / interrupt / TLS isolation)
cmake -S c_src -B build/linux-x64 -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build/linux-x64 -j2
ctest --test-dir build/linux-x64 --output-on-failure

# ASan + UBSan + LSan
cmake -S c_src -B build/linux-x64-asan -G Ninja -DCMAKE_BUILD_TYPE=Debug -DEUSQLITE_ENABLE_ASAN=ON
cmake --build build/linux-x64-asan -j2
ASAN_OPTIONS=detect_leaks=1:abort_on_error=1 ctest --test-dir build/linux-x64-asan --output-on-failure

# TSan (use `setarch x86_64 -R` on Linux 6.6+/WSL2 if ASLR conflicts)
cmake -S c_src -B build/linux-x64-tsan -G Ninja -DCMAKE_BUILD_TYPE=Debug -DEUSQLITE_ENABLE_TSAN=ON
cmake --build build/linux-x64-tsan -j2
setarch x86_64 -R ctest --test-dir build/linux-x64-tsan --output-on-failure
```

To run demos and Euphoria test suites from a clone (`eu.cfg` sets `-i include`):

```bash
cp -L build/linux-x64/libeusqlite.so lib/libeusqlite.so
eui -batch tests/t_sqlite_core.e
eui -batch tests/t_sqlite_types.e
eui -batch tests/t_sqlite_threaded.e
eui -batch demo/ext/sqlite/01_basic_crud.ex
```

## License

MIT License — see [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt) (SQLite `3.55.0` is Public Domain).
