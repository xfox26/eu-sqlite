# AGENTS.md — `eu-sqlite`

## Project Overview
- **Package:** `eu-sqlite` (official extension for the **Threaded Euphoria Bundle**)
- **Underlying C Library:** SQLite 3.x official amalgamation (Public Domain, zero external dependencies)
- **Targets:** `linux-x64`, `linux-x86`, `linux-arm64`, `linux-arm`, `windows-x64`, `windows-x86`

## Shared Ecosystem Hub (READ FIRST)
Before starting any phase, read `/home/doug/eu-ecosystem/`:
- `SPEC_BUNDLE.md` — package layout (`lib/`, `include/ext/sqlite/`, `demo/ext/sqlite/`, `docs/ext/sqlite/`), archive naming, `linux-arm`
- `SPEC_API_STYLE.md` — mandatory **2-layer API** ("Euphoria style": simple top-level + full submodules)
- `LOADER_TEMPLATE.e` — canonical shared-library loader (no `SetDllDirectoryW`, `object env_eudir = getenv("EUDIR")`)
- `DOCS_TEMPLATE.md` & `gen_ext_docs.py` — `--**` Markdown docstrings → `docs/ext/sqlite/{README,API,THREADING}.md`
- `CI_MATRIX.md` & `INSIGHTS_SHARED.md` — MinGW `-static-libgcc`, TSan/ASan, WSL2 3.8 GiB RAM limit (`-j2`), `[EINS-011]` (`C_SIZE_T`/`C_ULONGLONG` cross-arch), `[EINS-012]` (`euc` GCC 15 / tarball flags)
- `BUGS_AND_RISKS.md` — track `[RISK-040..043]`

## Rules
- Git identity: `Douglas Pereira <xfox26@gmail.com>`.
- Remote `origin` configured on `https://github.com/xfox26/eu-sqlite.git` (branch `main`). **ALWAYS `git push` immediately after every commit.**
- Execute one phase at a time following `/home/doug/eu-ecosystem/prompts/05_eu_sqlite.md`.
- Always pass `-batch </dev/null` when running Windows `.exe` binaries under WSL2 interop (and relative paths only). For SQLite on-disk WAL tests on Windows under WSL2, run from a real NTFS path (e.g., `/mnt/c/Users/Public/...`) — see `[RISK-043]`.
- Cap parallel builds at `-j2` (WSL2 has ~3.8 GiB RAM + 1 GiB swap).
- SQLite amalgamation is pinned to `3.55.0` (`SHA3-256: d1ae05ff834bde94ce8d795034d3727ea12fae09711b96703539ba580b824214`, `[RISK-040]`).
- Use bounded-buffer backpressure in the Writer Actor (`[RISK-041]`), expose `is_sql_null(x)`, and copy `sqlite3_errmsg()` into a `_Thread_local` buffer immediately on error (`[RISK-042]`).
- Include `docs/ext/sqlite/` in all 6 release archives per `SPEC_BUNDLE.md`.
- Update `/home/doug/eu-ecosystem/STATUS.md` and `ECOSYSTEM_STATE.json` after each milestone.
