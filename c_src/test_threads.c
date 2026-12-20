#include "eusqlite.h"

#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
  #include <windows.h>
  typedef HANDLE eu_thread_t;
  #define THREAD_FN DWORD WINAPI
  static int eu_thread_create(eu_thread_t *t, LPTHREAD_START_ROUTINE fn, void *arg) {
      *t = CreateThread(NULL, 0, fn, arg, 0, NULL);
      return (*t != NULL) ? 0 : -1;
  }
  static void eu_thread_join(eu_thread_t t) {
      WaitForSingleObject(t, INFINITE);
      CloseHandle(t);
  }
  static void eu_sleep_ms(unsigned ms) {
      Sleep(ms);
  }
#else
  #include <pthread.h>
  #include <time.h>
  typedef pthread_t eu_thread_t;
  #define THREAD_FN void *
  static int eu_thread_create(eu_thread_t *t, void *(*fn)(void *), void *arg) {
      return pthread_create(t, NULL, fn, arg);
  }
  static void eu_thread_join(eu_thread_t t) {
      pthread_join(t, NULL);
  }
  static void eu_sleep_ms(unsigned ms) {
      struct timespec ts;
      ts.tv_sec = (time_t)(ms / 1000);
      ts.tv_nsec = (long)(ms % 1000) * 1000000L;
      nanosleep(&ts, NULL);
  }
#endif

#define ASSERT_TRUE(cond, msg)                                                      \
    do {                                                                            \
        if (!(cond)) {                                                              \
            fprintf(stderr, "FAIL [%s:%d]: %s (err=%d: %s)\n",                      \
                    __FILE__, __LINE__, (msg), eusql_errcode(), eusql_errmsg());    \
            return 1;                                                               \
        }                                                                           \
    } while (0)

/* ---- Test 1: _Thread_local error isolation ---- */
typedef struct {
    int id;
    int ok;
} tls_arg_t;

static THREAD_FN tls_worker(void *raw) {
    tls_arg_t *arg = (tls_arg_t *)raw;
    char sql[128];
    snprintf(sql, sizeof(sql), "SELECT * FROM missing_tbl_thread_%d;", arg->id);

    eusql_db_t db = eusql_open(":memory:", EUSQL_OPEN_DEFAULT);
    if (db == 0) {
        arg->ok = 0;
        return 0;
    }

    int rc = eusql_exec(db, sql);
    char expected[64];
    snprintf(expected, sizeof(expected), "missing_tbl_thread_%d", arg->id);

    /* Keep checking TLS buffer after other threads execute failing SQL. */
    int ok = (rc != EUSQL_OK) && (strstr(eusql_errmsg(), expected) != NULL);
    for (int i = 0; i < 5; i++) {
        eu_sleep_ms(5);
        if (strstr(eusql_errmsg(), expected) == NULL) {
            ok = 0;
        }
    }

    /* Closing cleanly resets TLS error for this thread only. */
    eusql_close(db);
    arg->ok = ok;
    return 0;
}

static int test_tls_error_isolation(void) {
    enum { N = 4 };
    eu_thread_t th[N];
    tls_arg_t args[N];
    for (int i = 0; i < N; i++) {
        args[i].id = i + 1;
        args[i].ok = 0;
        ASSERT_TRUE(eu_thread_create(&th[i], tls_worker, &args[i]) == 0, "spawn tls worker");
    }
    for (int i = 0; i < N; i++) {
        eu_thread_join(th[i]);
        ASSERT_TRUE(args[i].ok == 1, "tls errmsg isolated per thread");
    }
    return 0;
}

/* ---- Test 2: cross-thread eusql_interrupt() ---- */
typedef struct {
    eusql_db_t db;
    atomic_int started;
    atomic_int finished;
} interrupt_ctx_t;

static THREAD_FN interruptor_worker(void *raw) {
    interrupt_ctx_t *ctx = (interrupt_ctx_t *)raw;
    while (atomic_load(&ctx->started) == 0) {
        eu_sleep_ms(1);
    }
    eu_sleep_ms(10);
    while (atomic_load(&ctx->finished) == 0) {
        eusql_interrupt(ctx->db);
        eu_sleep_ms(5);
    }
    return 0;
}

static int test_interrupt(void) {
    eusql_db_t db = eusql_open(":memory:", EUSQL_OPEN_DEFAULT);
    ASSERT_TRUE(db != 0, "open interrupt db");

    interrupt_ctx_t ctx;
    ctx.db = db;
    atomic_init(&ctx.started, 0);
    atomic_init(&ctx.finished, 0);

    eu_thread_t th;
    ASSERT_TRUE(eu_thread_create(&th, interruptor_worker, &ctx) == 0, "spawn interruptor");

    /* Very large recursive query that runs long enough to be interrupted cleanly. */
    const char *heavy_sql =
        "WITH RECURSIVE cnt(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM cnt WHERE x < 50000000) "
        "SELECT sum(x) FROM cnt;";

    eusql_stmt_t st = eusql_prepare(db, heavy_sql, -1);
    ASSERT_TRUE(st != 0, "prepare heavy query");

    atomic_store(&ctx.started, 1);
    int rc = eusql_step(st);
    atomic_store(&ctx.finished, 1);
    eu_thread_join(th);

    ASSERT_TRUE(rc == EUSQL_INTERRUPT, "step returned EUSQL_INTERRUPT");
    ASSERT_TRUE(eusql_finalize(st) == EUSQL_OK || eusql_errcode() == EUSQL_INTERRUPT, "finalize interrupted stmt");
    ASSERT_TRUE(eusql_close(db) == EUSQL_OK, "close interrupt db");
    return 0;
}

/* ---- Test 3: WAL concurrent writer + readers + online backup ---- */
typedef struct {
    const char *path;
    const char *bk_path;
    int target_rows;
    atomic_int *writer_done;
    int ok;
    int64_t last_seen;
} wal_ctx_t;

static THREAD_FN wal_writer(void *raw) {
    wal_ctx_t *ctx = (wal_ctx_t *)raw;
    eusql_db_t db = eusql_open(ctx->path, EUSQL_OPEN_DEFAULT);
    if (db == 0) {
        ctx->ok = 0;
        atomic_store(ctx->writer_done, 1);
        return 0;
    }
    eusql_busy_timeout(db, 5000);
    eusql_stmt_t ins = eusql_prepare(db, "INSERT INTO log (val) VALUES (?1);", -1);
    if (ins == 0) {
        eusql_close(db);
        ctx->ok = 0;
        atomic_store(ctx->writer_done, 1);
        return 0;
    }

    int ok = 1;
    for (int batch = 0; batch < ctx->target_rows / 10 && ok; batch++) {
        if (eusql_exec(db, "BEGIN IMMEDIATE;") != EUSQL_OK) {
            ok = 0;
            break;
        }
        for (int j = 0; j < 10; j++) {
            int64_t v = (int64_t)(batch * 10 + j + 1);
            if (eusql_reset(ins) != EUSQL_OK ||
                eusql_bind_int64(ins, 1, v) != EUSQL_OK ||
                eusql_step(ins) != EUSQL_DONE) {
                ok = 0;
                break;
            }
        }
        if (ok && eusql_exec(db, "COMMIT;") != EUSQL_OK) {
            ok = 0;
        }
        if (batch == ctx->target_rows / 20 && ok) {
            if (eusql_backup(db, ctx->bk_path) != EUSQL_OK) {
                ok = 0;
            }
        }
    }

    eusql_finalize(ins);
    eusql_close(db);
    ctx->ok = ok;
    atomic_store(ctx->writer_done, 1);
    return 0;
}

static THREAD_FN wal_reader(void *raw) {
    wal_ctx_t *ctx = (wal_ctx_t *)raw;
    eusql_db_t db = eusql_open(ctx->path, EUSQL_OPEN_READONLY);
    if (db == 0) {
        ctx->ok = 0;
        return 0;
    }
    eusql_busy_timeout(db, 5000);
    eusql_stmt_t q = eusql_prepare(db, "SELECT count(*) FROM log;", -1);
    if (q == 0) {
        eusql_close(db);
        ctx->ok = 0;
        return 0;
    }

    int ok = 1;
    int64_t prev = 0;
    for (;;) {
        int done = atomic_load(ctx->writer_done);
        if (eusql_reset(q) != EUSQL_OK) {
            ok = 0;
            break;
        }
        int rc = eusql_step(q);
        if (rc == EUSQL_ROW) {
            int64_t c = eusql_col_int64(q, 0);
            if (c < prev) {
                ok = 0;
                break;
            }
            prev = c;
        } else if (rc != EUSQL_DONE) {
            ok = 0;
            break;
        }
        if (done) {
            break;
        }
        eu_sleep_ms(1);
    }

    eusql_finalize(q);
    eusql_close(db);
    ctx->last_seen = prev;
    ctx->ok = ok;
    return 0;
}

static int test_wal_concurrent(void) {
    const char *path = "eusqlite_phase2_wal.db";
    const char *bk_path = "eusqlite_phase2_wal_bk.db";
    remove(path);
    remove("eusqlite_phase2_wal.db-wal");
    remove("eusqlite_phase2_wal.db-shm");
    remove(bk_path);
    remove("eusqlite_phase2_wal_bk.db-wal");
    remove("eusqlite_phase2_wal_bk.db-shm");

    eusql_db_t init = eusql_open(path, EUSQL_OPEN_DEFAULT);
    ASSERT_TRUE(init != 0, "init wal db");
    ASSERT_TRUE(eusql_exec(init, "PRAGMA journal_mode=WAL; CREATE TABLE log (id INTEGER PRIMARY KEY, val INT);") == EUSQL_OK,
                "setup wal schema");
    ASSERT_TRUE(eusql_close(init) == EUSQL_OK, "close init wal db");

    enum { TARGET_ROWS = 400, READERS = 3 };
    atomic_int writer_done;
    atomic_init(&writer_done, 0);

    wal_ctx_t wctx;
    wctx.path = path;
    wctx.bk_path = bk_path;
    wctx.target_rows = TARGET_ROWS;
    wctx.writer_done = &writer_done;
    wctx.ok = 0;
    wctx.last_seen = 0;

    eu_thread_t wt;
    eu_thread_t rt[READERS];
    wal_ctx_t rctx[READERS];

    ASSERT_TRUE(eu_thread_create(&wt, wal_writer, &wctx) == 0, "spawn wal writer");
    for (int i = 0; i < READERS; i++) {
        rctx[i].path = path;
        rctx[i].bk_path = bk_path;
        rctx[i].target_rows = TARGET_ROWS;
        rctx[i].writer_done = &writer_done;
        rctx[i].ok = 0;
        rctx[i].last_seen = 0;
        ASSERT_TRUE(eu_thread_create(&rt[i], wal_reader, &rctx[i]) == 0, "spawn wal reader");
    }

    eu_thread_join(wt);
    ASSERT_TRUE(wctx.ok == 1, "wal writer succeeded");
    for (int i = 0; i < READERS; i++) {
        eu_thread_join(rt[i]);
        ASSERT_TRUE(rctx[i].ok == 1, "wal reader succeeded");
        ASSERT_TRUE(rctx[i].last_seen == TARGET_ROWS, "wal reader observed all committed rows");
    }

    eusql_db_t bk = eusql_open(bk_path, EUSQL_OPEN_READONLY);
    ASSERT_TRUE(bk != 0, "open mid-write backup");
    eusql_stmt_t qb = eusql_prepare(bk, "SELECT count(*) FROM log;", -1);
    ASSERT_TRUE(qb != 0 && eusql_step(qb) == EUSQL_ROW, "query mid-write backup");
    int64_t bk_count = eusql_col_int64(qb, 0);
    ASSERT_TRUE(bk_count > 0 && bk_count <= TARGET_ROWS, "mid-write backup consistent");
    ASSERT_TRUE(eusql_finalize(qb) == EUSQL_OK, "finalize mid-write backup query");
    ASSERT_TRUE(eusql_close(bk) == EUSQL_OK, "close mid-write backup");

    remove(path);
    remove("eusqlite_phase2_wal.db-wal");
    remove("eusqlite_phase2_wal.db-shm");
    remove(bk_path);
    remove("eusqlite_phase2_wal_bk.db-wal");
    remove("eusqlite_phase2_wal_bk.db-shm");
    return 0;
}

int main(void) {
    printf("eusqlite threaded test — SQLite %s\n", eusql_version());
    if (test_tls_error_isolation() != 0) {
        return 1;
    }
    if (test_interrupt() != 0) {
        return 1;
    }
    if (test_wal_concurrent() != 0) {
        return 1;
    }
    printf("ALL PHASE 2 THREADED TESTS PASSED\n");
    return 0;
}
