# Live refresh latency across processes: a writer process commits rows into a
# watched table; this process listens with brass_on_change() and measures the
# time from commit to callback. Usage: Rscript bench/live_latency.R [n] [interval]
library(BrassDB)
args <- commandArgs(trailingOnly = TRUE)
n <- if (length(args)) as.integer(args[1]) else 300L
interval <- if (length(args) > 1) as.numeric(args[2]) else 0.1
cfg <- brass_config(engine = "postgres", host = Sys.getenv("BRASSDB_PG_HOST", "localhost"),
                    dbname = Sys.getenv("BRASSDB_PG_DBNAME", "brassdb_test"),
                    user = Sys.getenv("BRASSDB_PG_USER", "postgres"),
                    password = Sys.getenv("BRASSDB_PG_PASSWORD"))
brass_pool(cfg)
brass_execute("DROP TABLE IF EXISTS live_bench")
brass_execute("CREATE TABLE live_bench (id SERIAL PRIMARY KEY, sent DOUBLE PRECISION)")
brass_watch_table("live_bench")
seen <- 0L; lat <- numeric()
stop_it <- brass_on_change("live_bench", function(ch) {
  now <- as.numeric(Sys.time())
  r <- brass_query("SELECT id, sent FROM live_bench WHERE id > ? ORDER BY id", list(seen))
  if (nrow(r)) { lat <<- c(lat, now - r$sent); seen <<- max(r$id) }
}, interval = interval)
w <- callr::r_bg(function(cfg, n) {
  BrassDB::brass_pool(cfg); on.exit(BrassDB::brass_close())
  Sys.sleep(1)
  for (i in seq_len(n)) {
    BrassDB::brass_execute("INSERT INTO live_bench (sent) VALUES (?)", list(as.numeric(Sys.time())))
    Sys.sleep(stats::runif(1, 0.02, 0.2))
  }
}, args = list(cfg = cfg, n = n))
t_end <- Sys.time() + 120
while ((w$is_alive() || length(lat) < n) && Sys.time() < t_end) later::run_now(0.01)
stop_it(); brass_execute("DROP TABLE live_bench"); brass_close()
q <- stats::quantile(lat * 1000, c(.5, .95, .99, 1))
res <- data.frame(engine = "postgres", interval_s = interval, events = length(lat),
                  p50_ms = round(q[[1]], 1), p95_ms = round(q[[2]], 1), p99_ms = round(q[[3]], 1), max_ms = round(q[[4]], 1))
print(res)
out <- "bench/live_latency.csv"
utils::write.table(res, out, sep = ",", row.names = FALSE, col.names = !file.exists(out), append = file.exists(out))
