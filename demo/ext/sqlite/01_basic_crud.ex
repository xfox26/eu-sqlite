-- Demo 01: Basic CRUD, SQL_NULL, and automatic transaction rollback.
-- Run with: eui -batch demo/ext/sqlite/01_basic_crud.ex

include std/error.e
include std/try.e
include ext/sqlite/sqlite.e

function transfer(atom db, integer src_id, integer dst_id, integer amount)
	atom bal = db_scalar(db, "SELECT balance FROM accounts WHERE id = ?1", {src_id}, 0)
	if bal < amount then
		crash("insufficient funds")
	end if
	if db_exec(db, "UPDATE accounts SET balance = balance - ?1 WHERE id = ?2", {amount, src_id}) != EUSQL_OK then
		crash(db_errmsg())
	end if
	if db_exec(db, "UPDATE accounts SET balance = balance + ?1 WHERE id = ?2", {amount, dst_id}) != EUSQL_OK then
		crash(db_errmsg())
	end if
	return bal - amount
end function

printf(1, "SQLite engine version: %s\n", {db_version()})

atom db = db_open(":memory:")
if db = 0 then
	printf(2, "Failed to open DB: %s\n", {db_errmsg()})
	abort(1)
end if

integer _ = db_exec(db,
	"CREATE TABLE accounts (" &
	"  id INTEGER PRIMARY KEY," &
	"  owner TEXT NOT NULL," &
	"  balance INTEGER NOT NULL," &
	"  note TEXT" &
	");"
)

_ = db_exec(db, "INSERT INTO accounts (owner, balance, note) VALUES (?1, ?2, ?3)", {"Alice", 100, SQL_NULL})
_ = db_exec(db, "INSERT INTO accounts (owner, balance, note) VALUES (?1, ?2, ?3)", {"Bob", 40, "vip"})

-- Query all rows
sequence rows = db_query(db, "SELECT id, owner, balance, note FROM accounts ORDER BY id")
puts(1, "\nInitial accounts:\n")
for i = 1 to length(rows) do
	sequence r = rows[i]
	sequence note_txt = "(NULL)"
	if not is_sql_null(r[4]) then
		note_txt = r[4]
	end if
	printf(1, "  #%d %s: balance=%d, note=%s\n", {r[1], r[2], r[3], note_txt})
end for

-- Successful transaction
sequence tx1 = db_transaction(db, routine_id("transfer"), {1, 2, 25})
if tx1[1] = TRY_OK then
	printf(1, "\nTransfer succeeded; Alice remaining balance: %d\n", {tx1[2]})
end if

-- Failing transaction (rolled back automatically)
sequence tx2 = db_transaction(db, routine_id("transfer"), {1, 2, 500})
if tx2[1] = TRY_ERROR then
	printf(1, "Transfer rolled back cleanly: %s\n", {tx2[2]})
end if

-- Inspect single row & scalar
sequence alice = db_query_one(db, "SELECT owner, balance FROM accounts WHERE id = 1")
atom total = db_scalar(db, "SELECT sum(balance) FROM accounts")
printf(1, "\nFinal %s balance: %d (bank total: %d)\n", {alice[1], alice[2], total})

_ = db_close(db)
