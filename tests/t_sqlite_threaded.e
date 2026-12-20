-- Test suite: Multithreaded WAL stress, Writer Actor (bounded backpressure),
-- Parallel Read Pool, _Thread_local error isolation, online backup, and db_interrupt().

include std/filesys.e
include std/text.e
include std/thread.e
include ext/sqlite/sqlite.e
include ext/sqlite/sqlite_threaded.e

integer g_pass = 0
integer g_fail = 0

procedure check(integer cond, sequence msg)
	if cond then
		g_pass += 1
	else
		g_fail += 1
		printf(2, "FAIL [threaded]: %s\n", {msg})
	end if
end procedure

procedure check_eq(object got, object expected, sequence msg)
	if equal(got, expected) then
		g_pass += 1
	else
		g_fail += 1
		printf(2, "FAIL [threaded]: %s\n  got:      %s\n  expected: %s\n", {
			msg, sprint(got), sprint(expected)
		})
	end if
end procedure

procedure cleanup_db(sequence base)
	integer _
	if file_exists(base) then _ = delete_file(base) end if
	if file_exists(base & "-wal") then _ = delete_file(base & "-wal") end if
	if file_exists(base & "-shm") then _ = delete_file(base & "-shm") end if
end procedure

function tls_err_worker(integer id)
	atom db = db_open(":memory:")
	if db = 0 then
		return 0
	end if
	sequence needle = sprintf("missing_eu_tbl_%d", {id})
	integer rc = db_exec(db, "SELECT * FROM " & needle & ";")
	integer ok = (rc != EUSQL_OK) and (match(needle, db_errmsg()) > 0)
	for i = 1 to 5 do
		thread_sleep(0.005)
		if match(needle, db_errmsg()) = 0 then
			ok = 0
		end if
	end for
	integer _ = db_close(db)
	return ok
end function

function producer_worker(sequence writer, integer worker_id, integer count)
	integer ok = 1
	for i = 1 to count do
		integer val = worker_id * 10000 + i
		if db_writer_exec(writer, "INSERT INTO stress (worker, val) VALUES (?1, ?2)", {worker_id, val}) != CHAN_OK then
			ok = 0
			exit
		end if
	end for
	return ok
end function

function reader_stress_worker(sequence path, atom done_flag)
	atom db = db_open(path, {{"readonly", 1}, {"wal", 0}, {"busy_timeout", 5000}})
	if db = 0 then
		return -1
	end if
	atom prev = 0
	integer ok = 1
	while 1 do
		integer finished = shared_get(done_flag)
		object c = db_scalar(db, "SELECT count(*) FROM stress", {}, -1)
		if atom(c) = 0 or c < prev then
			ok = 0
			exit
		end if
		prev = c
		if finished then
			exit
		end if
		thread_sleep(0.002)
	end while
	integer _ = db_close(db)
	if ok then
		return prev
	end if
	return -1
end function

function interrupt_worker(atom db, atom delay_sec)
	thread_sleep(delay_sec)
	db_interrupt(db)
	return 1
end function

-- 1. _Thread_local error isolation across 4 concurrent OS threads
sequence tls_tids = repeat(0, 4)
for i = 1 to 4 do
	tls_tids[i] = thread_create(routine_id("tls_err_worker"), {i}, 1)
end for
for i = 1 to 4 do
	sequence jr = thread_join(tls_tids[i])
	check_eq(jr, {JOIN_OK, 1}, sprintf("TLS error isolated for worker %d", {i}))
end for

-- 2. Cross-thread db_interrupt()
atom idb = db_open(":memory:")
atom itid = thread_create(routine_id("interrupt_worker"), {idb, 0.02}, 1)
atom heavy = stmt_prepare(idb,
	"WITH RECURSIVE cnt(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM cnt WHERE x < 50000000) " &
	"SELECT sum(x) FROM cnt;"
)
integer irc = stmt_step(heavy)
sequence _ijr = thread_join(itid)
integer _ifin = stmt_finalize(heavy)
check_eq(irc, EUSQL_INTERRUPT, "cross-thread db_interrupt returns EUSQL_INTERRUPT")
check_eq(db_close(idb), EUSQL_OK, "close interrupted db")

-- 3. WAL Writer Actor (bounded backpressure) + 4 producers + 3 concurrent readers + online backup
sequence db_path = "t_threaded_wal.db"
sequence bk_path = "t_threaded_backup.db"
cleanup_db(db_path)
cleanup_db(bk_path)

atom init_db = db_open(db_path)
check(init_db != 0, "init WAL db")
check_eq(db_exec(init_db, "CREATE TABLE stress (id INTEGER PRIMARY KEY, worker INT, val INT);"), EUSQL_OK, "create stress table")
check_eq(db_close(init_db), EUSQL_OK, "close init WAL db")

-- Tight bounded queue (queue_cap=16) exercises real backpressure!
sequence writer = db_writer_start(db_path, {
	{"queue_cap", 16},
	{"batch_size", 20},
	{"batch_ms", 5}
})
atom done_flag = shared_create(0)

enum PRODUCERS = 4, PER_PRODUCER = 50, READERS = 3
integer expected_total = PRODUCERS * PER_PRODUCER

sequence ptids = repeat(0, PRODUCERS)
sequence rtids = repeat(0, READERS)
for i = 1 to PRODUCERS do
	ptids[i] = thread_create(routine_id("producer_worker"), {writer, i, PER_PRODUCER}, 1)
end for
for i = 1 to READERS do
	rtids[i] = thread_create(routine_id("reader_stress_worker"), {db_path, done_flag}, 1)
end for

for i = 1 to PRODUCERS do
	sequence pjr = thread_join(ptids[i])
	check_eq(pjr, {JOIN_OK, 1}, sprintf("producer %d completed", {i}))
end for

sequence fres = db_writer_flush(writer)
check_eq(fres[1], EUSQL_OK, "writer flush succeeded")
check_eq(fres[2], expected_total, "writer flush total == 200")

-- Trigger live online backup while readers are still active
atom bk_src = db_open(db_path, {{"readonly", 1}, {"wal", 0}})
check_eq(db_backup(bk_src, bk_path), EUSQL_OK, "online backup under active WAL readers")
check_eq(db_close(bk_src), EUSQL_OK, "close backup source")

shared_set(done_flag, 1)
for i = 1 to READERS do
	sequence rjr = thread_join(rtids[i])
	check_eq(rjr, {JOIN_OK, expected_total}, sprintf("WAL reader %d saw all %d rows monotonically", {i, expected_total}))
end for
shared_destroy(done_flag)

-- Verify sync write + writer_stop drain
sequence sres = db_writer_exec_sync(writer, "INSERT INTO stress (worker, val) VALUES (?1, ?2)", {99, 99999})
check_eq(sres[1], EUSQL_OK, "writer_exec_sync ok")
check_eq(sres[2], expected_total + 1, "writer_exec_sync rowid")
check_eq(sres[3], 1, "writer_exec_sync changes")

atom total_exec = db_writer_stop(writer)
check_eq(total_exec, expected_total + 1, "writer_stop drained count")

-- Post-stop send must return CHAN_CLOSED (-1) or wait — channel is destroyed, do not call.

-- Verify online backup snapshot
atom bk_db = db_open(bk_path, {{"readonly", 1}, {"wal", 0}})
check_eq(db_scalar(bk_db, "SELECT count(*) FROM stress"), expected_total, "backup snapshot row count")
check_eq(db_close(bk_db), EUSQL_OK, "close backup db")

-- 4. Parallel WAL Read Pool + deadlock-free db_pool_map_queries (batch > queue_cap)
sequence pool = db_read_pool_create(db_path, 3, {{"queue_cap", 4}})
sequence pq = db_pool_query(pool, "SELECT count(*) FROM stress")
check_eq(pq[1], EUSQL_OK, "pool_query ok")
check_eq(pq[2][1][1], expected_total + 1, "pool_query count")

sequence queries = {}
for i = 1 to 16 do
	integer wid = remainder(i - 1, PRODUCERS) + 1
	queries = append(queries, {"SELECT count(*) FROM stress WHERE worker = ?1", {wid}})
end for
sequence map_res = db_pool_map_queries(pool, queries)
check_eq(length(map_res), 16, "pool_map returned 16 results")
integer map_ok = 1
for i = 1 to 16 do
	if map_res[i][1] != EUSQL_OK or map_res[i][2][1][1] != PER_PRODUCER then
		map_ok = 0
	end if
end for
check_eq(map_ok, 1, "pool_map all 16 per-worker counts == 50 (batch > queue_cap)")

-- Error query through pool must report cleanly without killing workers
sequence perr = db_pool_query(pool, "SELECT * FROM does_not_exist_pool;")
check(perr[1] != EUSQL_OK, "pool_query reports SQL error")
sequence pok = db_pool_query(pool, "SELECT 42;")
check_eq(pok[1], EUSQL_OK, "pool worker healthy after SQL error")
check_eq(pok[2][1][1], 42, "pool worker returned 42")

db_read_pool_shutdown(pool)

cleanup_db(db_path)
cleanup_db(bk_path)

printf(1, "t_sqlite_threaded: %d passed, %d failed\n", {g_pass, g_fail})
if g_fail > 0 then
	abort(1)
end if
