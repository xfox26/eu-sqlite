#include "eusqlite.h"

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define ASSERT_TRUE(cond, msg)                                                      \
    do {                                                                            \
        if (!(cond)) {                                                              \
            fprintf(stderr, "FAIL [%s:%d]: %s (err=%d: %s)\n",                      \
                    __FILE__, __LINE__, (msg), eusql_errcode(), eusql_errmsg());    \
            return 1;                                                               \
        }                                                                           \
    } while (0)

static int test_memory_features(void) {
    eusql_db_t db = eusql_open(":memory:", EUSQL_OPEN_DEFAULT);
    ASSERT_TRUE(db != 0, "open :memory:");

    /* 1. Prepared statements with 64-bit integer, double, UTF-8 text, BLOB (\0), NULL */
    ASSERT_TRUE(eusql_exec(db, "CREATE TABLE items (id INTEGER PRIMARY KEY, big INT, dbl REAL, txt TEXT, raw BLOB, opt TEXT);") == EUSQL_OK,
                "create items");

    eusql_stmt_t ins = eusql_prepare(db, "INSERT INTO items (big, dbl, txt, raw, opt) VALUES (?1, ?2, ?3, ?4, ?5);", -1);
    ASSERT_TRUE(ins != 0, "prepare insert");

    const int64_t expected_big = INT64_C(9007199254740993); /* 2^53 + 1 */
    const double expected_dbl = 3.141592653589793;
    const char expected_txt[] = "ola mundo \xF0\x9F\x9A\x80"; /* UTF-8 + rocket emoji */
    const unsigned char expected_blob[6] = {0x00, 0x01, 0x7F, 0x00, 0xFF, 0x42};

    ASSERT_TRUE(eusql_bind_int64(ins, 1, expected_big) == EUSQL_OK, "bind int64");
    ASSERT_TRUE(eusql_bind_double(ins, 2, expected_dbl) == EUSQL_OK, "bind double");
    ASSERT_TRUE(eusql_bind_text(ins, 3, expected_txt, (int)(sizeof(expected_txt) - 1)) == EUSQL_OK, "bind text");
    ASSERT_TRUE(eusql_bind_blob(ins, 4, expected_blob, (int)sizeof(expected_blob)) == EUSQL_OK, "bind blob");
    ASSERT_TRUE(eusql_bind_null(ins, 5) == EUSQL_OK, "bind null");
    ASSERT_TRUE(eusql_step(ins) == EUSQL_DONE, "step insert");
    ASSERT_TRUE(eusql_finalize(ins) == EUSQL_OK, "finalize insert");

    eusql_stmt_t sel = eusql_prepare(db, "SELECT big, dbl, txt, raw, opt FROM items LIMIT 1;", -1);
    ASSERT_TRUE(sel != 0, "prepare select");
    ASSERT_TRUE(eusql_step(sel) == EUSQL_ROW, "step select row");
    ASSERT_TRUE(eusql_col_count(sel) == 5, "col count == 5");
    ASSERT_TRUE(eusql_col_type(sel, 0) == EUSQL_TYPE_INTEGER, "col 0 type INT");
    ASSERT_TRUE(eusql_col_int64(sel, 0) == expected_big, "col 0 int64 round-trip");
    ASSERT_TRUE(eusql_col_type(sel, 1) == EUSQL_TYPE_FLOAT, "col 1 type FLOAT");
    ASSERT_TRUE(fabs(eusql_col_double(sel, 1) - expected_dbl) < 1e-12, "col 1 double round-trip");
    ASSERT_TRUE(eusql_col_type(sel, 2) == EUSQL_TYPE_TEXT, "col 2 type TEXT");
    ASSERT_TRUE(eusql_col_bytes(sel, 2) == (int)(sizeof(expected_txt) - 1), "col 2 text len");
    ASSERT_TRUE(memcmp(eusql_col_text(sel, 2), expected_txt, sizeof(expected_txt) - 1) == 0, "col 2 text bytes");
    ASSERT_TRUE(eusql_col_type(sel, 3) == EUSQL_TYPE_BLOB, "col 3 type BLOB");
    ASSERT_TRUE(eusql_col_bytes(sel, 3) == (int)sizeof(expected_blob), "col 3 blob len");
    ASSERT_TRUE(memcmp(eusql_col_blob(sel, 3), expected_blob, sizeof(expected_blob)) == 0, "col 3 blob bytes");
    ASSERT_TRUE(eusql_col_type(sel, 4) == EUSQL_TYPE_NULL, "col 4 type NULL");
    ASSERT_TRUE(eusql_step(sel) == EUSQL_DONE, "step select done");
    ASSERT_TRUE(eusql_finalize(sel) == EUSQL_OK, "finalize select");

    /* 2. FTS5 */
    ASSERT_TRUE(eusql_exec(db, "CREATE VIRTUAL TABLE docs USING fts5(title, body);") == EUSQL_OK, "create fts5");
    ASSERT_TRUE(eusql_exec(db, "INSERT INTO docs VALUES ('euphoria', 'threaded sqlite integration');") == EUSQL_OK, "insert fts5");
    eusql_stmt_t fts = eusql_prepare(db, "SELECT count(*) FROM docs WHERE docs MATCH 'sqlite';", -1);
    ASSERT_TRUE(fts != 0 && eusql_step(fts) == EUSQL_ROW && eusql_col_int64(fts, 0) == 1, "fts5 match");
    ASSERT_TRUE(eusql_finalize(fts) == EUSQL_OK, "finalize fts5");

    /* 3. JSON / JSONB */
    eusql_stmt_t js = eusql_prepare(db, "SELECT json_extract(jsonb('{\"k\":42,\"name\":\"eu\"}'), '$.k');", -1);
    ASSERT_TRUE(js != 0 && eusql_step(js) == EUSQL_ROW && eusql_col_int64(js, 0) == 42, "json/jsonb extract");
    ASSERT_TRUE(eusql_finalize(js) == EUSQL_OK, "finalize json");

    /* 4. Math functions, R-Tree, dbstat, and default foreign_keys */
    eusql_stmt_t m = eusql_prepare(db, "SELECT sqrt(81.0);", -1);
    ASSERT_TRUE(m != 0 && eusql_step(m) == EUSQL_ROW && fabs(eusql_col_double(m, 0) - 9.0) < 1e-12, "math sqrt");
    ASSERT_TRUE(eusql_finalize(m) == EUSQL_OK, "finalize math");

    ASSERT_TRUE(eusql_exec(db, "CREATE VIRTUAL TABLE boxes USING rtree(id, minX, maxX, minY, maxY);") == EUSQL_OK, "create rtree");
    eusql_stmt_t dbs = eusql_prepare(db, "SELECT count(*) FROM dbstat;", -1);
    ASSERT_TRUE(dbs != 0 && eusql_step(dbs) == EUSQL_ROW && eusql_col_int64(dbs, 0) >= 1, "dbstat vtab");
    ASSERT_TRUE(eusql_finalize(dbs) == EUSQL_OK, "finalize dbstat");

    eusql_stmt_t fk = eusql_prepare(db, "PRAGMA foreign_keys;", -1);
    ASSERT_TRUE(fk != 0 && eusql_step(fk) == EUSQL_ROW && eusql_col_int64(fk, 0) == 1, "default foreign_keys=ON");
    ASSERT_TRUE(eusql_finalize(fk) == EUSQL_OK, "finalize fk");

    ASSERT_TRUE(eusql_close(db) == EUSQL_OK, "close :memory:");
    return 0;
}

static int test_disk_wal(void) {
    const char *path = "eusqlite_phase1_smoke.db";
    remove(path);
    remove("eusqlite_phase1_smoke.db-wal");
    remove("eusqlite_phase1_smoke.db-shm");

    eusql_db_t db = eusql_open(path, EUSQL_OPEN_DEFAULT);
    ASSERT_TRUE(db != 0, "open disk db");

    eusql_stmt_t wal = eusql_prepare(db, "PRAGMA journal_mode=WAL;", -1);
    ASSERT_TRUE(wal != 0 && eusql_step(wal) == EUSQL_ROW, "enable WAL");
    ASSERT_TRUE(strcmp(eusql_col_text(wal, 0), "wal") == 0, "journal_mode == wal");
    ASSERT_TRUE(eusql_finalize(wal) == EUSQL_OK, "finalize wal pragma");

    ASSERT_TRUE(eusql_exec(db, "CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT); INSERT INTO t (v) VALUES ('persisted');") == EUSQL_OK,
                "write disk table");
    ASSERT_TRUE(eusql_close(db) == EUSQL_OK, "close disk db");

    eusql_db_t db2 = eusql_open(path, EUSQL_OPEN_READONLY);
    ASSERT_TRUE(db2 != 0, "reopen disk db readonly");
    eusql_stmt_t q = eusql_prepare(db2, "SELECT v FROM t WHERE id = 1;", -1);
    ASSERT_TRUE(q != 0 && eusql_step(q) == EUSQL_ROW, "read persisted row");
    ASSERT_TRUE(strcmp(eusql_col_text(q, 0), "persisted") == 0, "persisted value match");
    ASSERT_TRUE(eusql_finalize(q) == EUSQL_OK, "finalize select");
    ASSERT_TRUE(eusql_close(db2) == EUSQL_OK, "close disk db readonly");

    remove(path);
    remove("eusqlite_phase1_smoke.db-wal");
    remove("eusqlite_phase1_smoke.db-shm");
    return 0;
}

int main(void) {
    printf("eusqlite smoke test — SQLite %s\n", eusql_version());
    if (test_memory_features() != 0) {
        return 1;
    }
    if (test_disk_wal() != 0) {
        return 1;
    }
    printf("ALL PHASE 1 SMOKE TESTS PASSED\n");
    return 0;
}
