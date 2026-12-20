-- Demo 02: Built-in SQLite extensions — FTS5, JSON/JSONB, math, R-Tree, and dbstat.
-- Run with: eui -batch demo/ext/sqlite/02_fts5_and_json.ex

include ext/sqlite/sqlite.e

atom db = db_open(":memory:")

-- 1. FTS5 full-text search
integer _ = db_exec(db, "CREATE VIRTUAL TABLE articles USING fts5(title, body);")
_ = db_exec(db, "INSERT INTO articles VALUES (?1, ?2)", {
	"Threaded Euphoria", "Lightweight native threads, channels, and shared state."
})
_ = db_exec(db, "INSERT INTO articles VALUES (?1, ?2)", {
	"SQLite WAL Mode", "Concurrent readers alongside a dedicated writer actor."
})

sequence hits = db_query(db, "SELECT title FROM articles WHERE articles MATCH ?1", {"concurrent OR channels"})
puts(1, "FTS5 matches:\n")
for i = 1 to length(hits) do
	printf(1, "  - %s\n", {hits[i][1]})
end for

-- 2. JSON and JSONB
_ = db_exec(db, "CREATE TABLE configs (id INTEGER PRIMARY KEY, doc BLOB);")
_ = db_exec(db, "INSERT INTO configs (doc) VALUES (jsonb(?1))", {
	"{\"service\":\"api\",\"workers\":4,\"tags\":[\"wal\",\"fts5\"]}"
})
sequence cfg = db_query_one(db,
	"SELECT json_extract(doc, '$.service'), " &
	"       json_extract(doc, '$.workers'), " &
	"       json_extract(doc, '$.tags[1]') " &
	"FROM configs WHERE id = 1"
)
printf(1, "\nJSONB config: service=%s, workers=%d, tag[1]=%s\n", cfg)

-- 3. Math functions
atom hyp = db_scalar(db, "SELECT round(sqrt(pow(3, 2) + pow(4, 2)), 2)")
printf(1, "\nMath sqrt(3^2 + 4^2) = %.2f\n", {hyp})

-- 4. R-Tree spatial index
_ = db_exec(db, "CREATE VIRTUAL TABLE boxes USING rtree(id, minX, maxX, minY, maxY);")
_ = db_exec(db, "INSERT INTO boxes VALUES (1, 0.0, 10.0, 0.0, 10.0);")
_ = db_exec(db, "INSERT INTO boxes VALUES (2, 20.0, 30.0, 20.0, 30.0);")
sequence spatial = db_query(db, "SELECT id FROM boxes WHERE maxX >= 5 AND minX <= 12 AND maxY >= 5 AND minY <= 12")
printf(1, "R-Tree hits overlapping (5..12, 5..12): %d (id=%d)\n", {length(spatial), spatial[1][1]})

-- 5. dbstat virtual table
atom pages = db_scalar(db, "SELECT count(*) FROM dbstat")
printf(1, "dbstat page entries: %d\n", {pages})

_ = db_close(db)
