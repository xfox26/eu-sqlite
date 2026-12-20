-- Demo 03: WAL concurrent Writer Actor (bounded backpressure) + Parallel Read Pool.
-- Run with: eui -batch demo/ext/sqlite/03_wal_parallel_readers_and_writer.ex

include std/filesys.e
include std/thread.e
include ext/sqlite/sqlite.e
include ext/sqlite/sqlite_threaded.e

sequence db_path = "demo_wal_concurrent.db"

procedure cleanup_db(sequence base)
	integer _
	if file_exists(base) then _ = delete_file(base) end if
	if file_exists(base & "-wal") then _ = delete_file(base & "-wal") end if
	if file_exists(base & "-shm") then _ = delete_file(base & "-shm") end if
end procedure

cleanup_db(db_path)

-- Initialize schema once with WAL defaults
atom init_db = db_open(db_path)
integer _ = db_exec(init_db, "CREATE TABLE metrics (id INTEGER PRIMARY KEY, bucket TEXT, val INTEGER);")
_ = db_close(init_db)

-- Start Writer Actor with bounded queue (queue_cap=64) and group commits
sequence writer = db_writer_start(db_path, {
	{"queue_cap", 64},
	{"batch_size", 50},
	{"batch_ms", 5}
})

-- Start 4 independent WAL read-only workers
sequence pool = db_read_pool_create(db_path, 4)

-- Enqueue 200 writes (blocks automatically if bounded queue fills up)
for i = 1 to 200 do
	sequence bkt = sprintf("b-%d", {remainder(i, 4)})
	_ = db_writer_exec(writer, "INSERT INTO metrics (bucket, val) VALUES (?1, ?2)", {bkt, i})
end for

-- Flush and confirm committed state
sequence sync_res = db_writer_exec_sync(writer, "INSERT INTO metrics (bucket, val) VALUES (?1, ?2)", {"b-0", 999})
printf(1, "Last sync rowid=%d, changes=%d\n", {sync_res[2], sync_res[3]})

-- Dispatch 4 bucket aggregations in parallel across the Read Pool
sequence queries = {
	{"SELECT 'b-0', count(*), sum(val) FROM metrics WHERE bucket = ?1", {"b-0"}},
	{"SELECT 'b-1', count(*), sum(val) FROM metrics WHERE bucket = ?1", {"b-1"}},
	{"SELECT 'b-2', count(*), sum(val) FROM metrics WHERE bucket = ?1", {"b-2"}},
	{"SELECT 'b-3', count(*), sum(val) FROM metrics WHERE bucket = ?1", {"b-3"}}
}
sequence results = db_pool_map_queries(pool, queries)
puts(1, "\nParallel WAL read results:\n")
for i = 1 to length(results) do
	if results[i][1] = EUSQL_OK then
		sequence r = results[i][2][1]
		printf(1, "  %s -> count=%d, sum=%d\n", r)
	else
		printf(2, "  query %d error: %s\n", {i, results[i][2]})
	end if
end for

atom executed = db_writer_stop(writer)
db_read_pool_shutdown(pool)
printf(1, "\nWriter actor drained cleanly (%d statements executed).\n", {executed})

cleanup_db(db_path)
