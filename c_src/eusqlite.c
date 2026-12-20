#include "eusqlite.h"

#include "sqlite3.h"

#include <string.h>

#define EUSQL_ERRMSG_CAP 512

/* Per-thread diagnostic snapshot (RISK-042). */
static _Thread_local int  tls_errcode = EUSQL_OK;
static _Thread_local char tls_errmsg[EUSQL_ERRMSG_CAP];

static void set_err(int code, const char *msg) {
    tls_errcode = code;
    if (msg != NULL && msg[0] != '\0') {
        size_t len = strlen(msg);
        if (len >= EUSQL_ERRMSG_CAP) {
            len = EUSQL_ERRMSG_CAP - 1;
        }
        memcpy(tls_errmsg, msg, len);
        tls_errmsg[len] = '\0';
    } else {
        tls_errmsg[0] = '\0';
    }
}

static void capture_db_err(sqlite3 *db, int rc) {
    if (rc == SQLITE_OK || rc == SQLITE_ROW || rc == SQLITE_DONE) {
        set_err(rc, "");
        return;
    }
    if (db != NULL) {
        set_err(rc, sqlite3_errmsg(db));
    } else {
        set_err(rc, sqlite3_errstr(rc));
    }
}

static void clear_err(void) {
    tls_errcode = EUSQL_OK;
    tls_errmsg[0] = '\0';
}

EUSQLITE_API const char *eusql_version(void) {
    return sqlite3_libversion();
}

EUSQLITE_API int eusql_errcode(void) {
    return tls_errcode;
}

EUSQLITE_API const char *eusql_errmsg(void) {
    return tls_errmsg;
}

EUSQLITE_API eusql_db_t eusql_open(const char *path, int flags) {
    if (path == NULL) {
        set_err(SQLITE_MISUSE, "path is NULL");
        return 0;
    }
    int open_flags = (flags == 0) ? (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE) : flags;
    /* Ensure serialized mode explicitly (matches -DSQLITE_THREADSAFE=1). */
    open_flags |= SQLITE_OPEN_FULLMUTEX;

    sqlite3 *db = NULL;
    int rc = sqlite3_open_v2(path, &db, open_flags, NULL);
    if (rc != SQLITE_OK) {
        capture_db_err(db, rc);
        if (db != NULL) {
            sqlite3_close(db);
        }
        return 0;
    }
    clear_err();
    return (eusql_db_t)(uintptr_t)db;
}

EUSQLITE_API int eusql_close(eusql_db_t db_handle) {
    if (db_handle == 0) {
        clear_err();
        return EUSQL_OK;
    }
    sqlite3 *db = (sqlite3 *)(uintptr_t)db_handle;
    int rc = sqlite3_close(db);
    capture_db_err(rc == SQLITE_OK ? NULL : db, rc);
    return rc;
}

EUSQLITE_API int eusql_exec(eusql_db_t db_handle, const char *sql) {
    if (db_handle == 0 || sql == NULL) {
        set_err(SQLITE_MISUSE, "invalid handle or SQL");
        return SQLITE_MISUSE;
    }
    sqlite3 *db = (sqlite3 *)(uintptr_t)db_handle;
    char *errmsg = NULL;
    int rc = sqlite3_exec(db, sql, NULL, NULL, &errmsg);
    if (rc != SQLITE_OK) {
        if (errmsg != NULL) {
            set_err(rc, errmsg);
            sqlite3_free(errmsg);
        } else {
            capture_db_err(db, rc);
        }
        return rc;
    }
    clear_err();
    return EUSQL_OK;
}

EUSQLITE_API eusql_stmt_t eusql_prepare(eusql_db_t db_handle, const char *sql, int sql_len) {
    if (db_handle == 0 || sql == NULL) {
        set_err(SQLITE_MISUSE, "invalid handle or SQL");
        return 0;
    }
    sqlite3 *db = (sqlite3 *)(uintptr_t)db_handle;
    sqlite3_stmt *stmt = NULL;
    int nbyte = (sql_len < 0) ? -1 : sql_len;
    int rc = sqlite3_prepare_v2(db, sql, nbyte, &stmt, NULL);
    if (rc != SQLITE_OK || stmt == NULL) {
        capture_db_err(db, rc == SQLITE_OK ? SQLITE_ERROR : rc);
        if (stmt != NULL) {
            sqlite3_finalize(stmt);
        }
        return 0;
    }
    clear_err();
    return (eusql_stmt_t)(uintptr_t)stmt;
}

EUSQLITE_API int eusql_reset(eusql_stmt_t stmt_handle) {
    if (stmt_handle == 0) {
        set_err(SQLITE_MISUSE, "invalid statement handle");
        return SQLITE_MISUSE;
    }
    sqlite3_stmt *stmt = (sqlite3_stmt *)(uintptr_t)stmt_handle;
    int rc = sqlite3_reset(stmt);
    capture_db_err(sqlite3_db_handle(stmt), rc);
    return rc;
}

EUSQLITE_API int eusql_finalize(eusql_stmt_t stmt_handle) {
    if (stmt_handle == 0) {
        clear_err();
        return EUSQL_OK;
    }
    sqlite3_stmt *stmt = (sqlite3_stmt *)(uintptr_t)stmt_handle;
    int rc = sqlite3_finalize(stmt);
    set_err(rc, rc == SQLITE_OK ? "" : sqlite3_errstr(rc));
    return rc;
}

EUSQLITE_API int eusql_bind_null(eusql_stmt_t stmt_handle, int index) {
    if (stmt_handle == 0) {
        set_err(SQLITE_MISUSE, "invalid statement handle");
        return SQLITE_MISUSE;
    }
    sqlite3_stmt *stmt = (sqlite3_stmt *)(uintptr_t)stmt_handle;
    int rc = sqlite3_bind_null(stmt, index);
    capture_db_err(sqlite3_db_handle(stmt), rc);
    return rc;
}

EUSQLITE_API int eusql_bind_int64(eusql_stmt_t stmt_handle, int index, int64_t value) {
    if (stmt_handle == 0) {
        set_err(SQLITE_MISUSE, "invalid statement handle");
        return SQLITE_MISUSE;
    }
    sqlite3_stmt *stmt = (sqlite3_stmt *)(uintptr_t)stmt_handle;
    int rc = sqlite3_bind_int64(stmt, index, (sqlite3_int64)value);
    capture_db_err(sqlite3_db_handle(stmt), rc);
    return rc;
}

EUSQLITE_API int eusql_bind_double(eusql_stmt_t stmt_handle, int index, double value) {
    if (stmt_handle == 0) {
        set_err(SQLITE_MISUSE, "invalid statement handle");
        return SQLITE_MISUSE;
    }
    sqlite3_stmt *stmt = (sqlite3_stmt *)(uintptr_t)stmt_handle;
    int rc = sqlite3_bind_double(stmt, index, value);
    capture_db_err(sqlite3_db_handle(stmt), rc);
    return rc;
}

EUSQLITE_API int eusql_bind_text(eusql_stmt_t stmt_handle, int index, const char *text, int len) {
    if (stmt_handle == 0) {
        set_err(SQLITE_MISUSE, "invalid statement handle");
        return SQLITE_MISUSE;
    }
    if (text == NULL) {
        return eusql_bind_null(stmt_handle, index);
    }
    sqlite3_stmt *stmt = (sqlite3_stmt *)(uintptr_t)stmt_handle;
    int nbyte = (len < 0) ? -1 : len;
    int rc = sqlite3_bind_text(stmt, index, text, nbyte, SQLITE_TRANSIENT);
    capture_db_err(sqlite3_db_handle(stmt), rc);
    return rc;
}

EUSQLITE_API int eusql_bind_blob(eusql_stmt_t stmt_handle, int index, const void *data, int len) {
    if (stmt_handle == 0) {
        set_err(SQLITE_MISUSE, "invalid statement handle");
        return SQLITE_MISUSE;
    }
    if (data == NULL) {
        if (len == 0) {
            sqlite3_stmt *stmt = (sqlite3_stmt *)(uintptr_t)stmt_handle;
            int rc = sqlite3_bind_blob(stmt, index, "", 0, SQLITE_TRANSIENT);
            capture_db_err(sqlite3_db_handle(stmt), rc);
            return rc;
        }
        return eusql_bind_null(stmt_handle, index);
    }
    if (len < 0) {
        set_err(SQLITE_MISUSE, "negative blob length");
        return SQLITE_MISUSE;
    }
    sqlite3_stmt *stmt = (sqlite3_stmt *)(uintptr_t)stmt_handle;
    int rc = sqlite3_bind_blob(stmt, index, data, len, SQLITE_TRANSIENT);
    capture_db_err(sqlite3_db_handle(stmt), rc);
    return rc;
}

EUSQLITE_API int eusql_step(eusql_stmt_t stmt_handle) {
    if (stmt_handle == 0) {
        set_err(SQLITE_MISUSE, "invalid statement handle");
        return SQLITE_MISUSE;
    }
    sqlite3_stmt *stmt = (sqlite3_stmt *)(uintptr_t)stmt_handle;
    int rc = sqlite3_step(stmt);
    capture_db_err(sqlite3_db_handle(stmt), rc);
    return rc;
}

EUSQLITE_API int eusql_col_count(eusql_stmt_t stmt_handle) {
    if (stmt_handle == 0) {
        return 0;
    }
    return sqlite3_column_count((sqlite3_stmt *)(uintptr_t)stmt_handle);
}

EUSQLITE_API int eusql_col_type(eusql_stmt_t stmt_handle, int col) {
    if (stmt_handle == 0) {
        return EUSQL_TYPE_NULL;
    }
    return sqlite3_column_type((sqlite3_stmt *)(uintptr_t)stmt_handle, col);
}

EUSQLITE_API int64_t eusql_col_int64(eusql_stmt_t stmt_handle, int col) {
    if (stmt_handle == 0) {
        return 0;
    }
    return (int64_t)sqlite3_column_int64((sqlite3_stmt *)(uintptr_t)stmt_handle, col);
}

EUSQLITE_API double eusql_col_double(eusql_stmt_t stmt_handle, int col) {
    if (stmt_handle == 0) {
        return 0.0;
    }
    return sqlite3_column_double((sqlite3_stmt *)(uintptr_t)stmt_handle, col);
}

EUSQLITE_API const char *eusql_col_text(eusql_stmt_t stmt_handle, int col) {
    if (stmt_handle == 0) {
        return "";
    }
    const unsigned char *s = sqlite3_column_text((sqlite3_stmt *)(uintptr_t)stmt_handle, col);
    return (s != NULL) ? (const char *)s : "";
}

EUSQLITE_API const void *eusql_col_blob(eusql_stmt_t stmt_handle, int col) {
    if (stmt_handle == 0) {
        return NULL;
    }
    return sqlite3_column_blob((sqlite3_stmt *)(uintptr_t)stmt_handle, col);
}

EUSQLITE_API int eusql_col_bytes(eusql_stmt_t stmt_handle, int col) {
    if (stmt_handle == 0) {
        return 0;
    }
    return sqlite3_column_bytes((sqlite3_stmt *)(uintptr_t)stmt_handle, col);
}
