# Analytics on DuckDB extracts vs the same queries on PostgreSQL.
# Rscript bench/analytics_bench.R <rows> <out.csv>   (BRASSDB_PG_* env: an owner login)
args <- commandArgs(trailingOnly = TRUE)
rows <- as.numeric(args[1]); out <- args[2]
suppressPackageStartupMessages(library(BrassDB))
brass_workload_pools(brass_config(application_name = "bench"), budgets = c(interactive = 2, report = 2))
brass_execute("DROP TABLE IF EXISTS bench_payments")
brass_execute("CREATE TABLE bench_payments (id BIGINT PRIMARY KEY, clinic_id INTEGER, account_id INTEGER, service TEXT, amount DOUBLE PRECISION, paid_at TIMESTAMP, updated_at TIMESTAMP)")
brass_execute(sprintf("INSERT INTO bench_payments SELECT g, 1 + g %% 3, 1 + (g::bigint * 7919) %% 20000, (ARRAY['consult','lab','pharmacy','imaging','hospital'])[1 + g %% 5],
                       round((random() * 50000)::numeric, 0), timestamp '2025-01-01' + (g %% 730) * interval '1 day' + (g %% 86400) * interval '1 second',
                       timestamp '2025-01-01' FROM generate_series(1, %d) g", as.integer(rows)))
brass_execute("CREATE INDEX ON bench_payments (paid_at)")
brass_execute("ANALYZE bench_payments")
d <- file.path(tempdir(), "extracts"); unlink(d, recursive = TRUE)
brass_analytics_setup(d, tables = list(bench_payments = list(key = "id", updated = "updated_at")), threads = 2, memory_limit = "2GB")
t0 <- Sys.time(); r <- brass_analytics_refresh(pool = "default"); full_s <- as.numeric(difftime(Sys.time(), t0, units = "secs"))
brass_execute("UPDATE bench_payments SET amount = amount + 1, updated_at = now() WHERE id % 1000 = 0")
t0 <- Sys.time(); r2 <- brass_analytics_refresh(pool = "default"); inc_s <- as.numeric(difftime(Sys.time(), t0, units = "secs"))
queries <- list(
  monthly_revenue_by_clinic = "SELECT clinic_id, date_trunc('month', paid_at) AS month, SUM(amount) AS revenue, COUNT(*) AS n FROM bench_payments GROUP BY 1, 2 ORDER BY 1, 2",
  service_mix_last_90_days = "SELECT service, SUM(amount) AS revenue, AVG(amount) AS avg_ticket FROM bench_payments WHERE paid_at >= timestamp '2026-10-01' GROUP BY 1 ORDER BY 2 DESC",
  top_accounts = "SELECT account_id, SUM(amount) AS total FROM bench_payments GROUP BY 1 ORDER BY 2 DESC LIMIT 20",
  distinct_accounts_per_month = "SELECT date_trunc('month', paid_at) AS month, COUNT(DISTINCT account_id) AS accounts FROM bench_payments GROUP BY 1 ORDER BY 1"
)
res <- list()
for (q in names(queries)) {
  for (engine in c("postgres", "duckdb")) {
    f <- if (engine == "duckdb") function() brass_analytics(queries[[q]], all_clinics = TRUE, fallback = FALSE)
         else function() brass_with_workload("report", function() brass_query(queries[[q]]))
    f()  # warm
    ms <- vapply(1:5, function(i) { t0 <- Sys.time(); f(); as.numeric(difftime(Sys.time(), t0, units = "secs")) * 1000 }, 0)
    res[[length(res) + 1]] <- data.frame(rows = rows, query = q, engine = engine, median_ms = round(median(ms), 1), min_ms = round(min(ms), 1))
  }
}
res <- do.call(rbind, res)
res$extract_full_s <- round(full_s, 2); res$extract_incremental_s <- round(inc_s, 2); res$incremental_rows <- r2$changed
res$environment <- sprintf("date=%s UTC; cores=%d; r=%s; brassdb=%s; duckdb=%s; pg=16", format(Sys.time(), "%Y-%m-%d %H:%M", tz = "UTC"),
                           parallel::detectCores(), getRversion(), packageVersion("BrassDB"), packageVersion("duckdb"))
write.table(res, out, sep = ",", row.names = FALSE, col.names = !file.exists(out), append = file.exists(out))
print(res[, 1:5]); cat("extract full", round(full_s, 1), "s; incremental", round(inc_s, 1), "s for", r2$changed, "rows\n")
brass_execute("DROP TABLE bench_payments")
