#include "eusqlite.h"

#include <limits.h>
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
    ASSERT_TRUE(eusql_busy_timeout(db, 5000) == EUSQL_OK, "busy_timeout");

    /* 1. Prepared statements: int64 extremes, double, UTF-8/emoji, BLOB (\0), NULL, clear_bindings */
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
    ASSERT_TRUE(eusql_last_insert_rowid(db) == 1, "last_insert_rowid == 1");
    ASSERT_TRUE(eusql_changes(db) == 1, "changes == 1");

    /* Reuse statement with clear_bindings() -> unbound params become NULL, plus INT64_MIN/MAX and empty blob/text */
    ASSERT_TRUE(eusql_reset(ins) == EUSQL_OK, "reset insert");
    ASSERT_TRUE(eusql_clear_bindings(ins) == EUSQL_OK, "clear_bindings");
    ASSERT_TRUE(eusql_bind_int64(ins, 1, INT64_MIN) == EUSQL_OK, "bind INT64_MIN");
    ASSERT_TRUE(eusql_bind_text(ins, 3, NULL, 0) == EUSQL_OK, "bind empty text");
    ASSERT_TRUE(eusql_bind_blob(ins, 4, NULL, 0) == EUSQL_OK, "bind empty blob");
    ASSERT_TRUE(eusql_step(ins) == EUSQL_DONE, "step insert row 2");
    ASSERT_TRUE(eusql_last_insert_rowid(db) == 2, "last_insert_rowid == 2");

    ASSERT_TRUE(eusql_reset(ins) == EUSQL_OK, "reset insert 3");
    ASSERT_TRUE(eusql_clear_bindings(ins) == EUSQL_OK, "clear_bindings 3");
    ASSERT_TRUE(eusql_bind_int64(ins, 1, INT64_MAX) == EUSQL_OK, "bind INT64_MAX");
    ASSERT_TRUE(eusql_step(ins) == EUSQL_DONE, "step insert row 3");
    ASSERT_TRUE(eusql_last_insert_rowid(db) == 3, "last_insert_rowid == 3");

    ASSERT_TRUE(eusql_finalize(ins) == EUSQL_OK, "finalize insert");

    /* Check column names and values */
    eusql_stmt_t sel = eusql_prepare(db, "SELECT big, dbl, txt, raw, opt FROM items ORDER BY id;", -1);
    ASSERT_TRUE(sel != 0, "prepare select");
    ASSERT_TRUE(eusql_step(sel) == EUSQL_ROW, "step select row 1");
    ASSERT_TRUE(eusql_col_count(sel) == 5, "col count == 5");
    ASSERT_TRUE(strcmp(eusql_col_name(sel, 0), "big") == 0, "col 0 name");
    ASSERT_TRUE(strcmp(eusql_col_name(sel, 3), "raw") == 0, "col 3 name");
    ASSERT_TRUE(strcmp(eusql_col_name(sel, 99), "") == 0, "col out-of-range name empty");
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

    ASSERT_TRUE(eusql_step(sel) == EUSQL_ROW, "step select row 2");
    ASSERT_TRUE(eusql_col_int64(sel, 0) == INT64_MIN, "col 0 INT64_MIN round-trip");
    ASSERT_TRUE(eusql_col_type(sel, 1) == EUSQL_TYPE_NULL, "cleared col 1 is NULL");
    ASSERT_TRUE(eusql_col_type(sel, 2) == EUSQL_TYPE_TEXT && eusql_col_bytes(sel, 2) == 0, "empty text round-trip");
    ASSERT_TRUE(eusql_col_type(sel, 3) == EUSQL_TYPE_BLOB && eusql_col_bytes(sel, 3) == 0, "empty blob round-trip");

    ASSERT_TRUE(eusql_step(sel) == EUSQL_ROW, "step select row 3");
    ASSERT_TRUE(eusql_col_int64(sel, 0) == INT64_MAX, "col 0 INT64_MAX round-trip");
    ASSERT_TRUE(eusql_col_type(sel, 2) == EUSQL_TYPE_NULL, "cleared col 2 is NULL");
    ASSERT_TRUE(eusql_col_type(sel, 3) == EUSQL_TYPE_NULL, "cleared col 3 is NULL");

    ASSERT_TRUE(eusql_step(sel) == EUSQL_DONE, "step select done");
    ASSERT_TRUE(eusql_finalize(sel) == EUSQL_OK, "finalize select");

    /* 2. changes() on multi-row update */
    ASSERT_TRUE(eusql_exec(db, "UPDATE items SET opt = 'updated';") == EUSQL_OK, "update all");
    ASSERT_TRUE(eusql_changes(db) == 3, "changes == 3");

    /* 3. FTS5 */
    ASSERT_TRUE(eusql_exec(db, "CREATE VIRTUAL TABLE docs USING fts5(title, body);") == EUSQL_OK, "create fts5");
    ASSERT_TRUE(eusql_exec(db, "INSERT INTO docs VALUES ('euphoria', 'threaded sqlite integration');") == EUSQL_OK, "insert fts5");
    eusql_stmt_t fts = eusql_prepare(db, "SELECT count(*) FROM docs WHERE docs MATCH 'sqlite';", -1);
    ASSERT_TRUE(fts != 0 && eusql_step(fts) == EUSQL_ROW && eusql_col_int64(fts, 0) == 1, "fts5 match");
    ASSERT_TRUE(eusql_finalize(fts) == EUSQL_OK, "finalize fts5");

    /* 4. JSON / JSONB */
    eusql_stmt_t js = eusql_prepare(db, "SELECT json_extract(jsonb('{\"k\":42,\"name\":\"eu\"}'), '$.k');", -1);
    ASSERT_TRUE(js != 0 && eusql_step(js) == EUSQL_ROW && eusql_col_int64(js, 0) == 42, "json/jsonb extract");
    ASSERT_TRUE(eusql_finalize(js) == EUSQL_OK, "finalize json");

    /* 5. Math functions, R-Tree, dbstat, and default foreign_keys */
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

    /* 6. Online backup (in-memory handle-to-handle) */
    eusql_db_t mem_bk = eusql_open(":memory:", EUSQL_OPEN_DEFAULT);
    ASSERT_TRUE(mem_bk != 0, "open backup :memory:");
    ASSERT_TRUE(eusql_backup_db(db, db) == EUSQL_MISUSE, "backup same handle rejected");
    ASSERT_TRUE(eusql_backup_db(db, mem_bk) == EUSQL_OK, "backup_db to memory");
    eusql_stmt_t cnt = eusql_prepare(mem_bk, "SELECT count(*) FROM items;", -1);
    ASSERT_TRUE(cnt != 0 && eusql_step(cnt) == EUSQL_ROW && eusql_col_int64(cnt, 0) == 3, "backup row count");
    ASSERT_TRUE(eusql_finalize(cnt) == EUSQL_OK, "finalize backup count");
    ASSERT_TRUE(eusql_close(mem_bk) == EUSQL_OK, "close backup :memory:");

    /* 7. Error snapshot survives subsequent close / invalid SQL */
    ASSERT_TRUE(eusql_exec(db, "SELECT * FROM nonexistent_table_xyz;") != EUSQL_OK, "error on missing table");
    ASSERT_TRUE(strstr(eusql_errmsg(), "nonexistent_table_xyz") != NULL, "errmsg mentions table");

    /* 8. Negative blob len rejected */
    eusql_stmt_t btest = eusql_prepare(db, "SELECT ?1;", -1);
    ASSERT_TRUE(btest != 0, "prepare bind err test");
    ASSERT_TRUE(eusql_bind_blob(btest, 1, "x", -5) == EUSQL_MISUSE, "negative blob len rejected");
    ASSERT_TRUE(eusql_finalize(btest) == EUSQL_OK, "finalize bind err test");

    ASSERT_TRUE(eusql_close(db) == EUSQL_OK, "close :memory:");
    return 0;
}

static int test_disk_wal_and_backup(void) {
    const char *path = "eusqlite_phase2_smoke.db";
    const char *bk_path = "eusqlite_phase2_backup.db";
    remove(path);
    remove("eusqlite_phase2_smoke.db-wal");
    remove("eusqlite_phase2_smoke.db-shm");
    remove(bk_path);
    remove("eusqlite_phase2_backup.db-wal");
    remove("eusqlite_phase2_backup.db-shm");

    eusql_db_t db = eusql_open(path, EUSQL_OPEN_DEFAULT);
    ASSERT_TRUE(db != 0, "open disk db");
    ASSERT_TRUE(eusql_busy_timeout(db, 5000) == EUSQL_OK, "disk busy_timeout");

    eusql_stmt_t wal = eusql_prepare(db, "PRAGMA journal_mode=WAL;", -1);
    ASSERT_TRUE(wal != 0 && eusql_step(wal) == EUSQL_ROW, "enable WAL");
    ASSERT_TRUE(strcmp(eusql_col_text(wal, 0), "wal") == 0, "journal_mode == wal");
    ASSERT_TRUE(eusql_finalize(wal) == EUSQL_OK, "finalize wal pragma");

    ASSERT_TRUE(eusql_exec(db, "CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT); INSERT INTO t (v) VALUES ('persisted');") == EUSQL_OK,
                "write disk table");

    /* Online backup to file while WAL db is open */
    ASSERT_TRUE(eusql_backup(db, bk_path) == EUSQL_OK, "online backup to file");
    ASSERT_TRUE(eusql_close(db) == EUSQL_OK, "close disk db");

    /* Verify original */
    eusql_db_t db2 = eusql_open(path, EUSQL_OPEN_READONLY);
    ASSERT_TRUE(db2 != 0, "reopen disk db readonly");
    eusql_stmt_t q = eusql_prepare(db2, "SELECT v FROM t WHERE id = 1;", -1);
    ASSERT_TRUE(q != 0 && eusql_step(q) == EUSQL_ROW, "read persisted row");
    ASSERT_TRUE(strcmp(eusql_col_text(q, 0), "persisted") == 0, "persisted value match");
    ASSERT_TRUE(eusql_finalize(q) == EUSQL_OK, "finalize select");
    ASSERT_TRUE(eusql_close(db2) == EUSQL_OK, "close disk db readonly");

    /* Verify backup */
    eusql_db_t bk = eusql_open(bk_path, EUSQL_OPEN_READONLY);
    ASSERT_TRUE(bk != 0, "open backup db readonly");
    eusql_stmt_t qb = eusql_prepare(bk, "SELECT v FROM t WHERE id = 1;", -1);
    ASSERT_TRUE(qb != 0 && eusql_step(qb) == EUSQL_ROW, "read backup row");
    ASSERT_TRUE(strcmp(eusql_col_text(qb, 0), "persisted") == 0, "backup value match");
    ASSERT_TRUE(eusql_finalize(qb) == EUSQL_OK, "finalize backup select");
    ASSERT_TRUE(eusql_close(bk) == EUSQL_OK, "close backup db");

    remove(path);
    remove("eusqlite_phase2_smoke.db-wal");
    remove("eusqlite_phase2_smoke.db-shm");
    remove(bk_path);
    remove("eusqlite_phase2_backup.db-wal");
    remove("eusqlite_phase2_backup.db-shm");
    return 0;
}

int main(void) {
    printf("eusqlite smoke test — SQLite %s (sizeof ptr=%zu, int64=%zu)\n",
           eusql_version(), sizeof(eusql_db_t), sizeof(int64_t));
    if (test_memory_features() != 0) {
        return 1;
    }
    if (test_disk_wal_and_backup() != 0) {
        return 1;
    }
    printf("ALL PHASE 2 SMOKE TESTS PASSED\n");
    return 0;
}
