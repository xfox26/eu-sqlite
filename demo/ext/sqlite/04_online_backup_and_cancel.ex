-- Demo 04: Live online backup and cross-thread query cancellation (db_interrupt).
-- Run with: eui -batch demo/ext/sqlite/04_online_backup_and_cancel.ex

include std/filesys.e
include std/thread.e
include ext/sqlite/sqlite.e

sequence src_path = "demo_live_src.db"
sequence bk_path  = "demo_live_backup.db"

procedure cleanup_db(sequence base)
	if file_exists(base) then delete_file(base) end if
	if file_exists(base & "-wal") then delete_file(base & "-wal") end if
	if file_exists(base & "-shm") then delete_file(base & "-shm") end if
end procedure

function canceller(atom db, atom delay_sec)
	thread_sleep(delay_sec)
	db_interrupt(db)
	return 1
end function

cleanup_db(src_path)
cleanup_db(bk_path)

-- 1. Online backup while source DB is open in WAL mode
atom src = db_open(src_path)
db_exec(src, "CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT);")
db_exec(src, "INSERT INTO notes (body) VALUES (?1)", {"snapshot item 1"})
db_exec(src, "INSERT INTO notes (body) VALUES (?1)", {"snapshot item 2"})

integer bk_rc = db_backup(src, bk_path)
printf(1, "Online backup status: %d (0 = EUSQL_OK)\n", {bk_rc})

atom bk = db_open(bk_path, {{"readonly", 1}, {"wal", 0}})
printf(1, "Backup row count: %d\n", {db_scalar(bk, "SELECT count(*) FROM notes")})
db_close(bk)

-- 2. Cross-thread cancellation of a long-running query using db_interrupt()
atom tid = thread_create(routine_id("canceller"), {src, 0.03}, 1)
atom heavy = stmt_prepare(src,
	"WITH RECURSIVE cnt(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM cnt WHERE x < 50000000) " &
	"SELECT sum(x) FROM cnt;"
)
integer step_rc = stmt_step(heavy)
thread_join(tid)
stmt_finalize(heavy)
printf(1, "Cancelled query result code: %d (EUSQL_INTERRUPT=%d)\n", {step_rc, EUSQL_INTERRUPT})

db_close(src)
cleanup_db(src_path)
cleanup_db(bk_path)
