skip_if_not_installed("duckdb")

seed_sales <- function(engine) {
  brass_execute(sprintf("CREATE TABLE sales (%s, day TEXT, amount REAL, clinic_id INTEGER, updated_at TEXT)", id_col(engine)))
  for (i in 1:200) brass_execute("INSERT INTO sales (day, amount, clinic_id, updated_at) VALUES (?, ?, ?, ?)",
                                 list(sprintf("2027-01-%02d", (i %% 28) + 1), i, (i %% 2) + 1, "2027-01-01 00:00:00"))
}

for (engine in test_engines()) {
  test_that(paste0("[", engine, "] extracts answer the same as the database, by clinic or all"), {
    local_pool(engine)
    seed_sales(engine)
    d <- withr::local_tempdir()
    brass_analytics_setup(d, tables = list(sales = list(key = "id", updated = "updated_at")), threads = 1)
    withr::defer(BrassDB:::analytics_close())
    r <- brass_analytics_refresh()
    expect_equal(r$rows, 200); expect_equal(r$mode, "full")
    q <- "SELECT day, SUM(amount) AS total FROM sales GROUP BY day ORDER BY day"
    a <- brass_analytics(q, all_clinics = TRUE)
    expect_identical(attr(a, "engine"), "duckdb")
    b <- brass_query(q)
    expect_equal(a$total, as.numeric(b$total))
    expect_equal(nrow(brass_analytics("SELECT * FROM sales WHERE amount > ?", list(150), all_clinics = TRUE)), 50L)
    # clinic view
    brass_close(); local_pool(engine, clinic_id = 1)
    expect_equal(brass_analytics("SELECT COUNT(*) AS n FROM sales")$n, 100)
    expect_equal(brass_analytics("SELECT COUNT(*) AS n FROM sales", all_clinics = TRUE)$n, 200)
  })

  test_that(paste0("[", engine, "] incremental refresh reads only changed rows"), {
    local_pool(engine)
    seed_sales(engine)
    d <- withr::local_tempdir()
    brass_analytics_setup(d, tables = list(sales = list(key = "id", updated = "updated_at")), threads = 1)
    withr::defer(BrassDB:::analytics_close())
    brass_analytics_refresh()
    brass_execute("UPDATE sales SET amount = 0, updated_at = '2027-02-01 00:00:00' WHERE id <= 10")
    brass_execute("INSERT INTO sales (day, amount, clinic_id, updated_at) VALUES ('2027-02-01', 1000, 1, '2027-02-01 00:00:00')")
    r <- brass_analytics_refresh()
    expect_equal(r$mode, "incremental"); expect_equal(r$changed, 11); expect_equal(r$rows, 201)
    a <- brass_analytics("SELECT SUM(amount) AS s FROM sales", all_clinics = TRUE)$s
    expect_equal(a, as.numeric(brass_query("SELECT SUM(amount) AS s FROM sales")$s))
    f <- brass_analytics_freshness()
    expect_equal(f$rows, 201); expect_lt(f$age_s, 60)
    expect_equal(brass_analytics_refresh(full = TRUE)$mode, "full")
  })

  test_that(paste0("[", engine, "] queries fall back to the report pool when DuckDB cannot answer"), {
    cfg <- test_config(engine)
    brass_workload_pools(cfg, budgets = c(interactive = 2, report = 1))
    withr::defer({ brass_close("default"); brass_close("default@report") })
    brass_execute("CREATE TABLE other (x INTEGER)")
    brass_execute("INSERT INTO other VALUES (1)")
    d <- withr::local_tempdir()
    brass_analytics_setup(d, tables = "other")
    withr::defer(BrassDB:::analytics_close())
    r <- brass_analytics("SELECT COUNT(*) AS n FROM other")
    expect_false(identical(attr(r, "engine"), "duckdb"))
    expect_equal(brass_metrics("default@report")$queries, 1L)
    expect_error(brass_analytics("SELECT 1 FROM other", fallback = FALSE), class = "brassdb_analytics")
    brass_analytics_refresh()
    expect_identical(attr(brass_analytics("SELECT COUNT(*) AS n FROM other"), "engine"), "duckdb")
    h <- brass_analytics_handler()
    expect_equal(h(list(tables = "other"), list())$rows, 1)
  })
}

test_that("repeated dashboard queries come from the cache until an extract changes", {
  local_pool("sqlite")
  seed_sales("sqlite")
  d <- withr::local_tempdir()
  brass_analytics_setup(d, tables = "sales", threads = 1)
  withr::defer(BrassDB:::analytics_close())
  brass_analytics_refresh()
  q <- "SELECT SUM(amount) AS s FROM sales"
  a1 <- brass_analytics(q, all_clinics = TRUE)
  hits0 <- BrassDB:::.brass$analytics_metrics$cache_hits %||% 0
  a2 <- brass_analytics(q, all_clinics = TRUE)
  expect_equal(BrassDB:::.brass$analytics_metrics$cache_hits, hits0 + 1)
  expect_identical(a1, a2)
  brass_execute("INSERT INTO sales (day, amount, clinic_id, updated_at) VALUES ('2027-03-01', 7, 1, '2027-03-01 00:00:00')")
  brass_analytics_refresh(full = TRUE)
  expect_equal(brass_analytics(q, all_clinics = TRUE)$s, a1$s + 7)
  expect_equal(brass_analytics(q, all_clinics = TRUE, cache = FALSE)$s, a1$s + 7)
})

for (engine in test_engines()) {
  test_that(paste0("[", engine, "] rows deleted in the database leave the extract, and the check sees drift"), {
    local_pool(engine)
    seed_sales(engine)
    d <- withr::local_tempdir()
    brass_analytics_setup(d, tables = list(sales = list(key = "id", updated = "updated_at"),
                                           log = list(key = "id", updated = "updated_at", deletes = FALSE)), threads = 1)
    brass_execute(sprintf("CREATE TABLE log (%s, updated_at TEXT)", id_col(engine)))
    for (i in 1:5) brass_execute("INSERT INTO log (updated_at) VALUES ('2027-01-01 00:00:00')")
    withr::defer(BrassDB:::analytics_close())
    brass_analytics_refresh()
    expect_true(all(brass_analytics_check()$status == "ok"))
    brass_execute("DELETE FROM sales WHERE id <= 7")
    brass_execute("DELETE FROM log WHERE id = 1")
    k <- brass_analytics_check()
    expect_equal(k$extra, c(7, 1)); expect_equal(k$status, c("differs", "differs"))
    expect_equal(brass_analytics_check(keys = FALSE)$status, c("differs", "differs"))
    dr <- brass_doctor()
    expect_equal(dr$status[dr$check == "extract_rows"], "warn")
    r <- brass_analytics_refresh()
    expect_equal(r$deleted, c(7, 0)); expect_equal(r$rows, c(193, 5))
    expect_equal(brass_analytics("SELECT COUNT(*) AS n FROM sales", all_clinics = TRUE)$n, 193)
    expect_equal(brass_analytics_check()$status, c("ok", "differs"))   # append-only table told to skip deletes
    expect_equal(brass_analytics_refresh(only = "log", full = TRUE)$rows, 4)
    # a row added after the refresh is only "stale"
    brass_execute("INSERT INTO sales (day, amount, clinic_id, updated_at) VALUES ('2027-03-01', 1, 1, '2027-03-01 00:00:00')")
    k <- brass_analytics_check()
    expect_equal(k$status, c("stale", "ok")); expect_equal(k$missing[1], 0)
  })
}
