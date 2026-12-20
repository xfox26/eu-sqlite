#include "eusqlite.h"

#include "sqlite3.h"

#include <string.h>

#if defined(_WIN32)
  #include <windows.h>
  static INIT_ONCE g_sqlite_init_once = INIT_ONCE_STATIC_INIT;
  static int g_sqlite_init_rc = SQLITE_OK;

  static BOOL CALLBACK eusql_init_cb(PINIT_ONCE once, PVOID param, PVOID *ctx) {
      (void)once;
      (void)param;
      (void)ctx;
      g_sqlite_init_rc = sqlite3_initialize();
      return TRUE;
  }

  static int eusql_ensure_init(void) {
      InitOnceExecuteOnce(&g_sqlite_init_once, eusql_init_cb, NULL, NULL);
      return g_sqlite_init_rc;
  }
#else
  #include <pthread.h>
  static pthread_once_t g_sqlite_init_once = PTHREAD_ONCE_INIT;
  static int g_sqlite_init_rc = SQLITE_OK;

  static void eusql_init_fn(void) {
      g_sqlite_init_rc = sqlite3_initialize();
  }

  static int eusql_ensure_init(void) {
      pthread_once(&g_sqlite_init_once, eusql_init_fn);
      return g_sqlite_init_rc;
  }
#endif

#define EUSQL_ERRMSG_CAP       512
#define EUSQL_BACKUP_PAGES     64
#define EUSQL_BACKUP_SLEEP_MS  5
#define EUSQL_BACKUP_MAX_WAIT  5000

/* Per-thread diagnostic snapshot (RISK-042).
 * Copies sqlite3_errmsg() immediately so later calls on any handle
 * or closing the db never invalidates the returned pointer.
 *
 * On Windows, use native Win32 TLS (TlsAlloc/TlsGetValue/TlsSetValue) instead of
 * _Thread_local so MinGW 'posix' toolchains (e.g. GitHub windows-latest GCC 15)
 * never pull in libwinpthread-1.dll via emutls.
 */
typedef struct {
    int  errcode;
    char errmsg[EUSQL_ERRMSG_CAP];
} eusql_tls_t;

#if defined(_WIN32)
  static DWORD       g_tls_index = TLS_OUT_OF_INDEXES;
  static eusql_tls_t g_tls_fallback;

  BOOL WINAPI DllMain(HINSTANCE hinst, DWORD reason, LPVOID reserved) {
      (void)hinst;
      (void)reserved;
      if (reason == DLL_PROCESS_ATTACH) {
          g_tls_index = TlsAlloc();
      } else if (reason == DLL_THREAD_DETACH) {
          if (g_tls_index != TLS_OUT_OF_INDEXES) {
              eusql_tls_t *p = (eusql_tls_t *)TlsGetValue(g_tls_index);
              if (p != NULL) {
                  HeapFree(GetProcessHeap(), 0, p);
                  TlsSetValue(g_tls_index, NULL);
              }
          }
      } else if (reason == DLL_PROCESS_DETACH) {
          if (g_tls_index != TLS_OUT_OF_INDEXES) {
              eusql_tls_t *p = (eusql_tls_t *)TlsGetValue(g_tls_index);
              if (p != NULL) {
                  HeapFree(GetProcessHeap(), 0, p);
              }
              TlsFree(g_tls_index);
              g_tls_index = TLS_OUT_OF_INDEXES;
          }
      }
      return TRUE;
  }

  static eusql_tls_t *eusql_tls(void) {
      if (g_tls_index == TLS_OUT_OF_INDEXES) {
          return &g_tls_fallback;
      }
      eusql_tls_t *p = (eusql_tls_t *)TlsGetValue(g_tls_index);
      if (p == NULL) {
          p = (eusql_tls_t *)HeapAlloc(GetProcessHeap(), HEAP_ZERO_MEMORY, sizeof(eusql_tls_t));
          if (p == NULL) {
              return &g_tls_fallback;
          }
          TlsSetValue(g_tls_index, p);
      }
      return p;
  }
#else
  static _Thread_local eusql_tls_t g_tls_state;
  static eusql_tls_t *eusql_tls(void) {
      return &g_tls_state;
  }
#endif

static void set_err(int code, const char *msg) {
    eusql_tls_t *tls = eusql_tls();
    tls->errcode = code;
    if (msg != NULL && msg[0] != '\0') {
        size_t len = strlen(msg);
        if (len >= EUSQL_ERRMSG_CAP) {
            len = EUSQL_ERRMSG_CAP - 1;
        }
        memcpy(tls->errmsg, msg, len);
        tls->errmsg[len] = '\0';
    } else {
        tls->errmsg[0] = '\0';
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
    eusql_tls_t *tls = eusql_tls();
    tls->errcode = EUSQL_OK;
    tls->errmsg[0] = '\0';
}

EUSQLITE_API const char *eusql_version(void) {
    return sqlite3_libversion();
}

EUSQLITE_API int eusql_errcode(void) {
    return eusql_tls()->errcode;
}

EUSQLITE_API const char *eusql_errmsg(void) {
    return eusql_tls()->errmsg;
}

EUSQLITE_API eusql_db_t eusql_open(const char *path, int flags) {
    if (path == NULL) {
        set_err(SQLITE_MISUSE, "path is NULL");
        return 0;
    }
    int init_rc = eusql_ensure_init();
    if (init_rc != SQLITE_OK) {
        set_err(init_rc, sqlite3_errstr(init_rc));
        return 0;
    }
    int open_flags = (flags == 0) ? (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE) : flags;
    /* Ensure serialized mode explicitly (matches -DSQLITE_THREADSAFE=1)
     * and keeps cross-thread eusql_interrupt() safe.
     */
    open_flags &= ~SQLITE_OPEN_NOMUTEX;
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

EUSQLITE_API int64_t eusql_last_insert_rowid(eusql_db_t db_handle) {
    if (db_handle == 0) {
        return 0;
    }
    return (int64_t)sqlite3_last_insert_rowid((sqlite3 *)(uintptr_t)db_handle);
}

EUSQLITE_API int eusql_changes(eusql_db_t db_handle) {
    if (db_handle == 0) {
        return 0;
    }
    return sqlite3_changes((sqlite3 *)(uintptr_t)db_handle);
}

EUSQLITE_API int eusql_busy_timeout(eusql_db_t db_handle, int ms) {
    if (db_handle == 0) {
        set_err(SQLITE_MISUSE, "invalid database handle");
        return SQLITE_MISUSE;
    }
    if (ms < 0) {
        ms = 0;
    }
    sqlite3 *db = (sqlite3 *)(uintptr_t)db_handle;
    int rc = sqlite3_busy_timeout(db, ms);
    capture_db_err(db, rc);
    return rc;
}

EUSQLITE_API void eusql_interrupt(eusql_db_t db_handle) {
    if (db_handle == 0) {
        return;
    }
    sqlite3_interrupt((sqlite3 *)(uintptr_t)db_handle);
}

EUSQLITE_API int eusql_backup_db(eusql_db_t src_handle, eusql_db_t dest_handle) {
    if (src_handle == 0 || dest_handle == 0) {
        set_err(SQLITE_MISUSE, "invalid source or destination database handle");
        return SQLITE_MISUSE;
    }
    if (src_handle == dest_handle) {
        set_err(SQLITE_MISUSE, "source and destination handles must differ");
        return SQLITE_MISUSE;
    }

    sqlite3 *src = (sqlite3 *)(uintptr_t)src_handle;
    sqlite3 *dest = (sqlite3 *)(uintptr_t)dest_handle;
    sqlite3_backup *bk = sqlite3_backup_init(dest, "main", src, "main");
    if (bk == NULL) {
        int rc = sqlite3_errcode(dest);
        if (rc == SQLITE_OK) {
            rc = SQLITE_ERROR;
        }
        capture_db_err(dest, rc);
        return rc;
    }

    int rc = SQLITE_OK;
    int waited_ms = 0;
    do {
        rc = sqlite3_backup_step(bk, EUSQL_BACKUP_PAGES);
        if (rc == SQLITE_OK) {
            waited_ms = 0;
        } else if (rc == SQLITE_BUSY || rc == SQLITE_LOCKED) {
            if (waited_ms >= EUSQL_BACKUP_MAX_WAIT) {
                break;
            }
            sqlite3_sleep(EUSQL_BACKUP_SLEEP_MS);
            waited_ms += EUSQL_BACKUP_SLEEP_MS;
        }
    } while (rc == SQLITE_OK || rc == SQLITE_BUSY || rc == SQLITE_LOCKED);

    int finish_rc = sqlite3_backup_finish(bk);
    if (rc != SQLITE_DONE) {
        capture_db_err(dest, rc);
        return rc;
    }
    if (finish_rc != SQLITE_OK) {
        capture_db_err(dest, finish_rc);
        return finish_rc;
    }

    clear_err();
    return EUSQL_OK;
}

EUSQLITE_API int eusql_backup(eusql_db_t src_handle, const char *dest_path) {
    if (src_handle == 0 || dest_path == NULL || dest_path[0] == '\0') {
        set_err(SQLITE_MISUSE, "invalid source handle or destination path");
        return SQLITE_MISUSE;
    }

    eusql_db_t dest_handle = eusql_open(dest_path, EUSQL_OPEN_DEFAULT);
    if (dest_handle == 0) {
        /* TLS error already populated by eusql_open(). */
        return eusql_tls()->errcode;
    }

    int rc = eusql_backup_db(src_handle, dest_handle);
    eusql_tls_t *tls = eusql_tls();
    int saved_err = tls->errcode;
    char saved_msg[EUSQL_ERRMSG_CAP];
    memcpy(saved_msg, tls->errmsg, sizeof(saved_msg));

    int close_rc = eusql_close(dest_handle);
    if (rc != EUSQL_OK) {
        set_err(saved_err, saved_msg);
        return rc;
    }
    if (close_rc != EUSQL_OK) {
        return close_rc;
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

EUSQLITE_API int eusql_clear_bindings(eusql_stmt_t stmt_handle) {
    if (stmt_handle == 0) {
        set_err(SQLITE_MISUSE, "invalid statement handle");
        return SQLITE_MISUSE;
    }
    sqlite3_stmt *stmt = (sqlite3_stmt *)(uintptr_t)stmt_handle;
    int rc = sqlite3_clear_bindings(stmt);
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
        if (len == 0) {
            sqlite3_stmt *stmt = (sqlite3_stmt *)(uintptr_t)stmt_handle;
            int rc = sqlite3_bind_text(stmt, index, "", 0, SQLITE_TRANSIENT);
            capture_db_err(sqlite3_db_handle(stmt), rc);
            return rc;
        }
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
    if (len < 0) {
        set_err(SQLITE_MISUSE, "negative blob length");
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

EUSQLITE_API const char *eusql_col_name(eusql_stmt_t stmt_handle, int col) {
    if (stmt_handle == 0) {
        return "";
    }
    const char *name = sqlite3_column_name((sqlite3_stmt *)(uintptr_t)stmt_handle, col);
    return (name != NULL) ? name : "";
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
