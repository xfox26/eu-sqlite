#ifndef EUSQLITE_H
#define EUSQLITE_H

#include <stddef.h>
#include <stdint.h>

#if defined(_WIN32) || defined(__CYGWIN__)
  #ifdef EUSQLITE_EXPORTS
    #define EUSQLITE_API __declspec(dllexport)
  #else
    #define EUSQLITE_API __declspec(dllimport)
  #endif
#elif defined(__GNUC__) || defined(__clang__)
  #define EUSQLITE_API __attribute__((visibility("default")))
#else
  #define EUSQLITE_API
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* Opaque flat handles (no double pointers exposed across FFI). */
typedef uintptr_t eusql_db_t;
typedef uintptr_t eusql_stmt_t;

/* Result codes matching SQLite primary codes. */
enum {
    EUSQL_OK         = 0,
    EUSQL_ERROR      = 1,
    EUSQL_BUSY       = 5,
    EUSQL_LOCKED     = 6,
    EUSQL_INTERRUPT  = 9,
    EUSQL_CONSTRAINT = 19,
    EUSQL_MISUSE     = 21,
    EUSQL_ROW        = 100,
    EUSQL_DONE       = 101
};

/* Column types matching SQLite fundamental datatypes. */
enum {
    EUSQL_TYPE_INTEGER = 1,
    EUSQL_TYPE_FLOAT   = 2,
    EUSQL_TYPE_TEXT    = 3,
    EUSQL_TYPE_BLOB    = 4,
    EUSQL_TYPE_NULL    = 5
};

/* Open flags (subset of SQLITE_OPEN_*). */
enum {
    EUSQL_OPEN_READONLY  = 0x00000001,
    EUSQL_OPEN_READWRITE = 0x00000002,
    EUSQL_OPEN_CREATE    = 0x00000004,
    EUSQL_OPEN_DEFAULT   = 0x00000006, /* READWRITE | CREATE */
    EUSQL_OPEN_URI       = 0x00000040,
    EUSQL_OPEN_MEMORY    = 0x00000080
};

/* Connection, diagnostics, and database control. */
EUSQLITE_API const char *eusql_version(void);
EUSQLITE_API eusql_db_t  eusql_open(const char *path, int flags);
EUSQLITE_API int         eusql_close(eusql_db_t db);
EUSQLITE_API int         eusql_exec(eusql_db_t db, const char *sql);
EUSQLITE_API int         eusql_errcode(void);
EUSQLITE_API const char *eusql_errmsg(void);
EUSQLITE_API int64_t     eusql_last_insert_rowid(eusql_db_t db);
EUSQLITE_API int         eusql_changes(eusql_db_t db);
EUSQLITE_API int         eusql_busy_timeout(eusql_db_t db, int ms);
EUSQLITE_API void        eusql_interrupt(eusql_db_t db);
EUSQLITE_API int         eusql_backup(eusql_db_t src_db, const char *dest_path);
EUSQLITE_API int         eusql_backup_db(eusql_db_t src_db, eusql_db_t dest_db);

/* Prepared statements. */
EUSQLITE_API eusql_stmt_t eusql_prepare(eusql_db_t db, const char *sql, int sql_len);
EUSQLITE_API int          eusql_reset(eusql_stmt_t stmt);
EUSQLITE_API int          eusql_clear_bindings(eusql_stmt_t stmt);
EUSQLITE_API int          eusql_finalize(eusql_stmt_t stmt);

EUSQLITE_API int eusql_bind_null(eusql_stmt_t stmt, int index);
EUSQLITE_API int eusql_bind_int64(eusql_stmt_t stmt, int index, int64_t value);
EUSQLITE_API int eusql_bind_double(eusql_stmt_t stmt, int index, double value);
EUSQLITE_API int eusql_bind_text(eusql_stmt_t stmt, int index, const char *text, int len);
EUSQLITE_API int eusql_bind_blob(eusql_stmt_t stmt, int index, const void *data, int len);

EUSQLITE_API int         eusql_step(eusql_stmt_t stmt);
EUSQLITE_API int         eusql_col_count(eusql_stmt_t stmt);
EUSQLITE_API const char *eusql_col_name(eusql_stmt_t stmt, int col);
EUSQLITE_API int         eusql_col_type(eusql_stmt_t stmt, int col);
EUSQLITE_API int64_t     eusql_col_int64(eusql_stmt_t stmt, int col);
EUSQLITE_API double      eusql_col_double(eusql_stmt_t stmt, int col);
EUSQLITE_API const char *eusql_col_text(eusql_stmt_t stmt, int col);
EUSQLITE_API const void *eusql_col_blob(eusql_stmt_t stmt, int col);
EUSQLITE_API int         eusql_col_bytes(eusql_stmt_t stmt, int col);

#ifdef __cplusplus
}
#endif

#endif /* EUSQLITE_H */
