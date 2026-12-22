--**
-- **Layer 2 — Threaded API (Writer Actor & Parallel WAL Read Pool)** (`namespace sqlite_threaded`).
--
-- Built directly on `std/thread.e` for high-concurrency WAL workloads:
-- - **Writer Actor (`db_writer_*`):** dedicated OS thread reading from a bounded channel
--   (`queue_cap`, default `256`) for backpressure (`[RISK-041]`) and group-commit batching.
-- - **Parallel WAL Read Pool (`db_read_pool_*` / `db_pool_*`):** independent read-only
--   WAL connection per worker thread with deadlock-free `db_pool_map_queries()`.
--
-- All handles and channel messages are pure Euphoria sequences (zero `std/map.e` cross-thread risk).

namespace sqlite_threaded

include std/thread.e
include ext/sqlite/sqlite.e

constant
	WRITER_TAG = "__EUSQL_WRITER__",
	POOL_TAG   = "__EUSQL_READ_POOL__",
	CMD_EXEC   = 1,
	CMD_SYNC   = 2,
	CMD_FLUSH  = 3,
	POOL_QUERY = 10

function opt_get(sequence opts, sequence key, object default_val)
	for i = 1 to length(opts) do
		object kv = opts[i]
		if sequence(kv) and length(kv) >= 2 and sequence(kv[1]) and equal(kv[1], key) then
			return kv[2]
		end if
	end for
	return default_val
end function

procedure notify_waiters(sequence waiters, integer rc, sequence errmsg)
	for i = 1 to length(waiters) do
		sequence w = waiters[i]
		atom rch = w[1]
		if rc = EUSQL_OK then
			integer _ = chan_send(rch, {EUSQL_OK, w[2], w[3]})
		else
			integer _ = chan_send(rch, {rc, errmsg, 0})
		end if
	end for
end procedure

function writer_loop(sequence path, atom cmd_chan, integer batch_size, integer batch_ms, integer wal, integer busy_ms, integer fk)
	atom db = db_open(path, {
		{"wal", wal},
		{"busy_timeout", busy_ms},
		{"foreign_keys", fk}
	})
	if db = 0 then
		-- Drain any queued sync/flush callers with error so nobody hangs forever.
		while 1 do
			sequence msg = chan_recv(cmd_chan)
			if msg[1] != CHAN_OK then
				exit
			end if
			sequence cmd = msg[2]
			if cmd[1] = CMD_SYNC or cmd[1] = CMD_FLUSH then
				integer _ = chan_send(cmd[4], {EUSQL_ERROR, db_errmsg(), 0})
			end if
		end while
		return EUSQL_ERROR
	end if

	atom total_exec = 0
	atom wait_sec = batch_ms / 1000.0
	if wait_sec < 0.001 then
		wait_sec = 0.001
	end if

	integer closed = 0
	while closed = 0 do
		sequence first = chan_recv(cmd_chan)
		if first[1] != CHAN_OK then
			exit
		end if

		sequence pending = {first[2]}
		integer force_commit = (first[2][1] = CMD_SYNC or first[2][1] = CMD_FLUSH)

		while length(pending) < batch_size and force_commit = 0 do
			sequence nxt = chan_select({{SELECT_RECV, cmd_chan}}, wait_sec)
			if nxt[1] = SELECT_RECV then
				pending = append(pending, nxt[3])
				if nxt[3][1] = CMD_SYNC or nxt[3][1] = CMD_FLUSH then
					force_commit = 1
				end if
			elsif nxt[1] = SELECT_CLOSED then
				closed = 1
				exit
			else
				exit
			end if
		end while

		-- Execute the entire batch inside one transaction (group commit).
		integer tx_rc = db_begin(db, "IMMEDIATE")
		sequence waiters = {}
		if tx_rc != EUSQL_OK then
			sequence tx_err = db_errmsg()
			for i = 1 to length(pending) do
				sequence cmd = pending[i]
				if cmd[1] = CMD_SYNC or cmd[1] = CMD_FLUSH then
					integer _ = chan_send(cmd[4], {tx_rc, tx_err, 0})
				end if
			end for
		else
			for i = 1 to length(pending) do
				sequence cmd = pending[i]
				integer kind = cmd[1]
				if kind = CMD_FLUSH then
					waiters = append(waiters, {cmd[4], total_exec, 0})
				else
					integer rc = db_exec(db, cmd[2], cmd[3])
					if rc = EUSQL_OK then
						total_exec += 1
						if kind = CMD_SYNC then
							waiters = append(waiters, {cmd[4], db_last_insert_rowid(db), db_changes(db)})
						end if
					else
						if kind = CMD_SYNC then
							integer _ = chan_send(cmd[4], {rc, db_errmsg(), 0})
						end if
					end if
				end if
			end for

			integer c_rc = db_commit(db)
			if c_rc != EUSQL_OK then
				sequence c_err = db_errmsg()
				integer _ = db_rollback(db)
				notify_waiters(waiters, c_rc, c_err)
			else
				notify_waiters(waiters, EUSQL_OK, "")
			end if
		end if
	end while

	integer _ = db_close(db)
	return total_exec
end function

function read_worker_loop(sequence path, atom cmd_chan, integer busy_ms)
	atom db = db_open(path, {
		{"readonly", 1},
		{"busy_timeout", busy_ms},
		{"wal", 0}
	})

	while 1 do
		sequence msg = chan_recv(cmd_chan)
		if msg[1] != CHAN_OK then
			exit
		end if
		sequence req = msg[2]
		integer tag = req[1]
		integer req_id = req[2]
		sequence sql = req[3]
		sequence params = req[4]
		atom reply_chan = req[5]

		if db = 0 then
			integer _ = chan_send(reply_chan, {req_id, EUSQL_ERROR, db_errmsg()})
		elsif tag = POOL_QUERY then
			object rows = db_query(db, sql, params)
			if atom(rows) then
				integer _ = chan_send(reply_chan, {req_id, db_errcode(), db_errmsg()})
			else
				integer _ = chan_send(reply_chan, {req_id, EUSQL_OK, rows})
			end if
		end if
	end while

	if db != 0 then
		integer _ = db_close(db)
	end if
	return EUSQL_OK
end function

--**
-- Start a dedicated Writer Actor thread for serialized, batched WAL writes with
-- bounded-buffer backpressure (`[RISK-041]`).
--
-- Parameters:
-- - `path`: database file path (WAL enabled by default).
-- - `opts`: optional sequence of `{key, value}` pairs:
--   - `{"queue_cap", n}` — bounded channel capacity (default `256`, minimum `1`).
--   - `{"batch_size", n}` — max commands per transaction batch (default `64`).
--   - `{"batch_ms", ms}` — max batching window in milliseconds (default `10`).
--   - `{"wal", 0|1}` — enable WAL journal mode (default `1`).
--   - `{"busy_timeout", ms}` — SQLite busy timeout (default `5000`).
--   - `{"foreign_keys", 0|1}` — enable foreign key checks (default `1`).
--
-- Returns:
-- Writer handle sequence to pass to `db_writer_*` functions and `db_writer_stop()`.
public function db_writer_start(sequence path, sequence opts = {})
	integer queue_cap = opt_get(opts, "queue_cap", 256)
	integer batch_size = opt_get(opts, "batch_size", 64)
	integer batch_ms = opt_get(opts, "batch_ms", 10)
	integer wal = opt_get(opts, "wal", 1)
	integer busy_ms = opt_get(opts, "busy_timeout", 5000)
	integer fk = opt_get(opts, "foreign_keys", 1)

	if queue_cap < 1 then
		queue_cap = 1
	end if
	if batch_size < 1 then
		batch_size = 1
	end if
	if batch_ms < 1 then
		batch_ms = 1
	end if

	atom cmd_chan = chan_create(queue_cap)
	atom tid = thread_create(routine_id("writer_loop"), {path, cmd_chan, batch_size, batch_ms, wal, busy_ms, fk}, 1)
	return {WRITER_TAG, tid, cmd_chan, queue_cap, path}
end function

--**
-- Enqueue a fire-and-forget write statement on the Writer Actor.
-- Blocks if the bounded queue is full (backpressure).
--
-- Parameters:
-- - `writer`: handle returned by `db_writer_start()`.
-- - `sql`: UTF-8 SQL write statement.
-- - `params`: optional positional parameter sequence (default `{}`).
--
-- Returns:
-- `CHAN_OK` (`1`) when queued, or `CHAN_CLOSED` (`-1`) if the writer is stopping/stopped.
public function db_writer_exec(sequence writer, sequence sql, sequence params = {})
	return chan_send(writer[3], {CMD_EXEC, sql, params, 0})
end function

--**
-- Non-blocking attempt to enqueue a write statement on the Writer Actor.
--
-- Parameters:
-- - `writer`: handle returned by `db_writer_start()`.
-- - `sql`: UTF-8 SQL write statement.
-- - `params`: optional positional parameter sequence (default `{}`).
--
-- Returns:
-- `CHAN_OK` (`1`) if queued, `CHAN_FULL` (`0`) if bounded queue is full, or `CHAN_CLOSED` (`-1`).
public function db_writer_try_exec(sequence writer, sequence sql, sequence params = {})
	return chan_try_send(writer[3], {CMD_EXEC, sql, params, 0})
end function

--**
-- Execute a write statement synchronously on the Writer Actor and wait until committed.
-- Forces immediate batch commit so the caller does not wait for the full `batch_ms` window.
--
-- Parameters:
-- - `writer`: handle returned by `db_writer_start()`.
-- - `sql`: UTF-8 SQL write statement.
-- - `params`: optional positional parameter sequence (default `{}`).
--
-- Returns:
-- `{EUSQL_OK, last_insert_rowid, changes}` on commit, or `{errcode, errmsg, 0}` on failure.
public function db_writer_exec_sync(sequence writer, sequence sql, sequence params = {})
	atom rch = chan_create(1)
	integer sent = chan_send(writer[3], {CMD_SYNC, sql, params, rch})
	if sent != CHAN_OK then
		chan_destroy(rch)
		return {EUSQL_MISUSE, "writer channel is closed", 0}
	end if
	sequence res = chan_recv(rch)
	chan_destroy(rch)
	if res[1] != CHAN_OK then
		return {EUSQL_ERROR, "writer stopped before replying", 0}
	end if
	return res[2]
end function

--**
-- Wait until all previously queued writes on the Writer Actor have been committed.
--
-- Parameters:
-- - `writer`: handle returned by `db_writer_start()`.
--
-- Returns:
-- `{EUSQL_OK, total_executed, 0}` on success, or `{errcode, errmsg, 0}` on failure.
public function db_writer_flush(sequence writer)
	atom rch = chan_create(1)
	integer sent = chan_send(writer[3], {CMD_FLUSH, "", {}, rch})
	if sent != CHAN_OK then
		chan_destroy(rch)
		return {EUSQL_MISUSE, "writer channel is closed", 0}
	end if
	sequence res = chan_recv(rch)
	chan_destroy(rch)
	if res[1] != CHAN_OK then
		return {EUSQL_ERROR, "writer stopped before flushing", 0}
	end if
	return res[2]
end function

--**
-- Gracefully stop the Writer Actor: closes the command queue, waits for all buffered
-- writes to drain and commit, joins the worker thread, and frees the channel.
--
-- Parameters:
-- - `writer`: handle returned by `db_writer_start()`.
--
-- Returns:
-- Total number of executed statements on success, or `-1` on worker failure.
public function db_writer_stop(sequence writer)
	atom tid = writer[2]
	atom cmd_chan = writer[3]
	chan_close(cmd_chan)
	sequence jr = thread_join(tid)
	chan_destroy(cmd_chan)
	if jr[1] = JOIN_OK then
		return jr[2]
	end if
	return -1
end function

--**
-- Create a parallel WAL Read Pool where each worker owns an independent read-only connection.
--
-- Parameters:
-- - `path`: path to an existing SQLite database (recommended: WAL mode).
-- - `num_workers`: worker thread count (`<= 0` selects `min(thread_cpu_count(), 4)`).
-- - `opts`: optional `{key, value}` pairs:
--   - `{"queue_cap", n}` — bounded request queue capacity (default `max(16, num_workers * 8)`).
--   - `{"busy_timeout", ms}` — SQLite busy timeout (default `5000`).
--
-- Returns:
-- Read pool handle sequence to pass to `db_pool_query()`, `db_pool_map_queries()`, and `db_read_pool_shutdown()`.
public function db_read_pool_create(sequence path, integer num_workers = 0, sequence opts = {})
	if num_workers <= 0 then
		num_workers = thread_cpu_count()
		if num_workers < 1 then
			num_workers = 1
		elsif num_workers > 4 then
			num_workers = 4
		end if
	end if

	integer default_cap = num_workers * 8
	if default_cap < 16 then
		default_cap = 16
	end if
	integer queue_cap = opt_get(opts, "queue_cap", default_cap)
	if queue_cap < 1 then
		queue_cap = 1
	end if
	integer busy_ms = opt_get(opts, "busy_timeout", 5000)

	atom cmd_chan = chan_create(queue_cap)
	sequence tids = repeat(0, num_workers)
	for i = 1 to num_workers do
		tids[i] = thread_create(routine_id("read_worker_loop"), {path, cmd_chan, busy_ms}, 1)
	end for

	return {POOL_TAG, tids, cmd_chan, num_workers, queue_cap, path}
end function

--**
-- Execute a single read-only query on the Read Pool and return its result.
--
-- Parameters:
-- - `pool`: handle returned by `db_read_pool_create()`.
-- - `sql`: UTF-8 SQL read query.
-- - `params`: optional positional parameter sequence (default `{}`).
--
-- Returns:
-- `{EUSQL_OK, rows}` on success, or `{errcode, errmsg}` on failure.
public function db_pool_query(sequence pool, sequence sql, sequence params = {})
	atom rch = chan_create(1)
	integer sent = chan_send(pool[3], {POOL_QUERY, 1, sql, params, rch})
	if sent != CHAN_OK then
		chan_destroy(rch)
		return {EUSQL_MISUSE, "read pool is shut down"}
	end if
	sequence res = chan_recv(rch)
	chan_destroy(rch)
	if res[1] != CHAN_OK then
		return {EUSQL_ERROR, "read pool shut down before replying"}
	end if
	return {res[2][2], res[2][3]}
end function

--**
-- Execute a batch of read-only queries in parallel across the Read Pool, preserving input order.
-- Uses interleaved `chan_select` send/receive so it never deadlocks even when `length(queries) > queue_cap`.
--
-- Parameters:
-- - `pool`: handle returned by `db_read_pool_create()`.
-- - `queries`: sequence where each element is either a SQL string `"SELECT ..."` or `{sql, params}`.
--
-- Returns:
-- Sequence of `{EUSQL_OK, rows}` / `{errcode, errmsg}` results aligned with `queries`.
public function db_pool_map_queries(sequence pool, sequence queries)
	integer n = length(queries)
	if n = 0 then
		return {}
	end if

	atom cmd_chan = pool[3]
	integer num_workers = pool[4]
	integer rcap = num_workers * 2
	if rcap < 8 then
		rcap = 8
	end if
	if rcap > n then
		rcap = n
	end if
	atom results_chan = chan_create(rcap)
	sequence results = repeat({EUSQL_ERROR, "unexecuted"}, n)

	integer next_send = 1
	integer received = 0
	while received < n do
		if next_send <= n then
			object q = queries[next_send]
			sequence sql
			sequence params
			if sequence(q) and length(q) = 2 and sequence(q[1]) and sequence(q[2]) then
				sql = q[1]
				params = q[2]
			else
				sql = q
				params = {}
			end if
			sequence req = {POOL_QUERY, next_send, sql, params, results_chan}
			integer sr = chan_try_send(cmd_chan, req)
			if sr = CHAN_OK then
				next_send += 1
				continue
			elsif sr = CHAN_CLOSED then
				for j = next_send to n do
					results[j] = {EUSQL_MISUSE, "read pool is shut down"}
					received += 1
				end for
				next_send = n + 1
				continue
			end if

			-- Queue full: multiplex send and receive to avoid deadlock.
			sequence sel = chan_select({{SELECT_SEND, cmd_chan, req}, {SELECT_RECV, results_chan}})
			if sel[1] = SELECT_SEND then
				next_send += 1
			elsif sel[1] = SELECT_RECV then
				sequence item = sel[3]
				results[item[1]] = {item[2], item[3]}
				received += 1
			elsif sel[1] = SELECT_CLOSED then
				for j = next_send to n do
					results[j] = {EUSQL_MISUSE, "read pool is shut down"}
					received += 1
				end for
				next_send = n + 1
			end if
		else
			sequence got = chan_recv(results_chan)
			if got[1] != CHAN_OK then
				exit
			end if
			sequence item = got[2]
			results[item[1]] = {item[2], item[3]}
			received += 1
		end if
	end while

	chan_destroy(results_chan)
	return results
end function

--**
-- Gracefully shut down a Read Pool: closes the request queue, joins all worker threads,
-- and destroys the shared channel.
--
-- Parameters:
-- - `pool`: handle returned by `db_read_pool_create()`.
public procedure db_read_pool_shutdown(sequence pool)
	sequence tids = pool[2]
	atom cmd_chan = pool[3]
	chan_close(cmd_chan)
	for i = 1 to length(tids) do
		sequence _ = thread_join(tids[i])
	end for
	chan_destroy(cmd_chan)
end procedure
