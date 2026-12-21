# Rows per second into PostgreSQL 16: brass_bulk_insert() (COPY, and the
# INSERT path used under row-level security) against one brass_execute() a row.
suppressPackageStartupMessages(library(BrassDB))
cfg <- brass_config("postgres", host = Sys.getenv("BRASSDB_PG_HOST", "localhost"), dbname = Sys.getenv("BRASSDB_PG_DB", "brassdb_test"),
                    user = Sys.getenv("BRASSDB_PG_USER", "postgres"), password = Sys.getenv("BRASSDB_PG_PASSWORD"))
brass_pool(cfg)
brass_execute("DROP TABLE IF EXISTS bench_bulk")
brass_execute("CREATE TABLE bench_bulk (id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY, device TEXT, value DOUBLE PRECISION, taken TIMESTAMPTZ)")
n <- 200000
d <- data.frame(device = sprintf("d%05d", seq_len(n) %% 5000), value = runif(n), taken = Sys.time() - seq_len(n))
time <- function(f) as.numeric(system.time(f())["elapsed"])
copy_s <- time(function() brass_bulk_insert("bench_bulk", d))
insert_s <- time(function() brass_with_connection(function(con) brass_transaction(function() {
  for (s in seq(1, n, by = 5000)) DBI::dbAppendTable(con, "bench_bulk", d[s:min(n, s + 4999), ], copy = FALSE)
})))
m <- 2000
row_s <- time(function() for (i in seq_len(m)) brass_execute("INSERT INTO bench_bulk (device, value, taken) VALUES (?, ?, ?)", list(d$device[i], d$value[i], d$taken[i])))
out <- data.frame(method = c("brass_bulk_insert (COPY)", "multi-row INSERT, 5,000 a statement (row-level security path)", "brass_execute, one row at a time"),
                  rows = c(n, n, m), seconds = round(c(copy_s, insert_s, row_s), 2))
out$rows_per_second <- round(out$rows / out$seconds)
print(out)
utils::write.csv(out, "bench/bulk_insert.csv", row.names = FALSE)
brass_execute("DROP TABLE bench_bulk")
brass_close()
