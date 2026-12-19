# 0.7.0: native writes, keyed locks, gap-free numbers, workload budgets,
# pool budgets, heartbeats and the doctor.

test_that("write_lock defaults follow sqlite_compat and are validated", {
  wl <- function(...) BrassDB:::write_lock_of(brass_config("postgres", dbname = "x", ...))
  expect_identical(wl(), "none")
  expect_identical(wl(sqlite_compat = TRUE), "database")
  expect_identical(wl(sqlite_compat = TRUE, write_lock = "none"), "none")
  cfg <- brass_config("postgres", dbname = "x")
  cfg$sqlite_compat <- TRUE
  expect_identical(BrassDB:::write_lock_of(cfg), "database")
  withr::local_envvar(BRASSDB_WRITE_LOCK = "none")
  expect_identical(wl(sqlite_compat = TRUE), "none")
  expect_error(brass_config("postgres", dbname = "x", write_lock = "table"), class = "brassdb_config")
})

test_that("compat pools with write_lock = 'none' take no database-wide lock", {
  skip_if(!"postgres" %in% test_engines(), "PostgreSQL not configured")
  cfg <- test_config("postgres")
  cfg$sqlite_compat <- TRUE
  cfg$schema <- attr(cfg, "schema")
  cfg$write_lock <- "none"
  brass_pool(cfg, name = "native", replace = TRUE)
  withr::defer(brass_close("native"))
  brass_install_sqlite_compat("native")
  n <- brass_transaction(function(con) DBI::dbGetQuery(con,
         "SELECT COUNT(*) n FROM pg_locks WHERE locktype = 'advisory' AND objid = 4242004 AND pid = pg_backend_pid()")$n,
         pool = "native")
  expect_equal(as.integer(n), 0L)
})

for (engine in test_engines()) {
  test_that(paste0("[", engine, "] brass_lock needs a transaction and holds a keyed lock"), {
    local_pool(engine)
    expect_error(brass_lock("x"), class = "brassdb_config")
    expect_error(brass_transaction(function() brass_lock("")), class = "brassdb_config")
    held <- brass_transaction(function() {
      brass_lock("invoice:2027")
      if (engine == "postgres") brass_query("SELECT COUNT(*) AS n FROM pg_locks WHERE locktype = 'advisory' AND pid = pg_backend_pid()")$n
      else 1
    })
    expect_equal(as.integer(held), 1L)
  })

  test_that(paste0("[", engine, "] brass_next_number is gap-free and gives a rolled-back number back"), {
    local_pool(engine)
    expect_error(brass_next_number("inv"), class = "brassdb_config")
    expect_equal(brass_transaction(function() brass_next_number("inv")), 1)
    expect_equal(brass_transaction(function() brass_next_number("inv")), 2)
    expect_error(brass_transaction(function() { brass_next_number("inv"); stop("boom") }), "boom")
    expect_equal(brass_transaction(function() brass_next_number("inv")), 3)
    expect_equal(brass_transaction(function() brass_next_number("rcpt", start = 1000)), 1000)
    expect_equal(brass_transaction(function() brass_next_number("rcpt", start = 1000)), 1001)
  })
}

test_that("[postgres] 6 native writer processes get unique, gap-free invoice numbers", {
  skip_on_cran()
  skip_if(!"postgres" %in% test_engines(), "PostgreSQL not configured")
  skip_if_not_installed("callr")
  cfg <- local_pool("postgres")
  brass_execute(sprintf("CREATE TABLE invoices (%s, number BIGINT NOT NULL UNIQUE, proc INTEGER)", id_col("postgres")))
  worker <- function(cfg, proc, n) {
    BrassDB::brass_pool(cfg)
    on.exit(BrassDB::brass_close())
    got <- numeric()
    for (i in seq_len(n)) got <- c(got, BrassDB::brass_transaction(function() {
      k <- BrassDB::brass_next_number("invoice")
      BrassDB::brass_execute("INSERT INTO invoices (number, proc) VALUES (?, ?)", list(k, proc))
      k
    }))
    got
  }
  procs <- lapply(1:6, function(p) callr::r_bg(worker, args = list(cfg = cfg, proc = p, n = 20)))
  for (p in procs) p$wait(timeout = 120000)
  got <- unlist(lapply(procs, function(p) p$get_result()))
  expect_equal(sort(got), as.numeric(1:120))
  expect_equal(sort(brass_query("SELECT number FROM invoices")$number), as.numeric(1:120))
})

test_that("brass_scan_serial_patterns lists read-then-write code", {
  d <- withr::local_tempdir()
  writeLines(c("x <- dbGetQuery(con, 'SELECT COALESCE(MAX(number), 0) + 1 AS n FROM invoices')",
               "id <- dbGetQuery(con, 'SELECT last_insert_rowid()')",
               "ok <- 1"), file.path(d, "a.R"))
  writeLines("SELECT COUNT(*) + 1 FROM receipts;", file.path(d, "b.sql"))
  s <- brass_scan_serial_patterns(d)
  expect_setequal(s$kind, c("max_plus_one", "last_insert_rowid", "count_plus_one"))
  expect_equal(nrow(brass_scan_serial_patterns(withr::local_tempdir())), 0L)
})

for (engine in test_engines()) {
  test_that(paste0("[", engine, "] brass_with_workload routes to the workload's own pool"), {
    cfg <- test_config(engine)
    brass_workload_pools(cfg, budgets = c(interactive = 3, report = 2), timeouts_ms = c(report = 123000))
    withr::defer({ brass_close("default"); brass_close("default@report") })
    expect_true(all(c("default", "default@report") %in% brass_pools()))
    expect_equal(get_ctx("default")$config$pool_max, 3L)
    expect_equal(get_ctx("default@report")$config$pool_max, 2L)
    brass_query("SELECT 1 AS x")
    brass_with_workload("report", function() brass_query("SELECT 1 AS x"))
    brass_with_workload("report", function() brass_query("SELECT 1 AS x"))
    expect_equal(brass_metrics("default")$queries, 1L)
    expect_equal(brass_metrics("default@report")$queries, 2L)
    if (engine == "postgres") {
      st <- brass_with_workload("report", function() brass_query("SELECT current_setting('statement_timeout') AS s")$s)
      expect_equal(st, "123s")
    }
    # an open interactive transaction keeps its connection
    in_tx <- brass_transaction(function() brass_with_workload("report", function() brass_in_transaction()))
    expect_true(in_tx)
    # an unknown workload falls back to the base pool
    brass_with_workload("nightly", function() brass_query("SELECT 1 AS x"))
    expect_gte(brass_metrics("default")$queries, 2L)
    expect_error(brass_workload_pools(cfg, budgets = c(report = 2), name = "x"), class = "brassdb_config")
  })
}

test_that("brass_pool_budget fits every process into max_connections", {
  b <- brass_pool_budget(6, max_connections = 100)
  expect_lte(b$total, 100 - 10)
  expect_equal(sum(b$per_process) * 6 + 2, b$total)
  expect_named(b$per_process, c("interactive", "report", "job"))
  expect_true(b$per_process[["interactive"]] >= b$per_process[["report"]])
  expect_match(b$summary, "6 app processes")
  small <- brass_pool_budget(1, max_connections = 100)
  expect_lte(sum(small$per_process), 12)
  expect_error(brass_pool_budget(40, max_connections = 100), class = "brassdb_config")
  expect_error(brass_pool_budget(0), class = "brassdb_config")
})

for (engine in test_engines()) {
  test_that(paste0("[", engine, "] heartbeats show every process and its metrics"), {
    skip_if_not_installed("callr")
    cfg <- local_pool(engine)
    brass_query("SELECT 1 AS x")
    brass_heartbeat("demo", port = 3838)
    child <- function(cfg) {
      BrassDB::brass_pool(cfg); on.exit(BrassDB::brass_close())
      for (i in 1:5) BrassDB::brass_query("SELECT 1 AS x")
      BrassDB::brass_heartbeat("demo", port = 3839)
      TRUE
    }
    expect_true(callr::r(child, args = list(cfg = cfg)))
    s <- brass_runtime_status("demo")
    expect_equal(nrow(s), 2L)
    expect_true(all(s$alive))
    expect_setequal(s$port, c(3838L, 3839L))
    expect_true(any(s$queries >= 5))
    brass_heartbeat("demo", port = 3838)
    expect_equal(nrow(brass_runtime_status("demo")), 2L)
    expect_equal(brass_runtime_prune(older_than_hours = 0) >= 0, TRUE)
  })

  test_that(paste0("[", engine, "] brass_doctor reports and flags what it finds"), {
    local_pool(engine)
    brass_job_setup()
    brass_heartbeat("demo")
    bdir <- withr::local_tempdir()
    d <- brass_doctor(backup_dir = bdir, app = "demo", app_processes = 2)
    expect_s3_class(d, "brass_doctor")
    expect_true(all(d$status %in% c("ok", "warn", "fail", "skip")))
    expect_equal(d$status[d$check == "connect"], "ok")
    expect_equal(d$status[d$check == "backup"], "fail")
    expect_equal(d$status[d$check == "processes"], "fail")
    expect_equal(d$status[d$check == "jobs"], "ok")
    writeLines("x", file.path(bdir, "demo.dump"))
    d2 <- brass_doctor(backup_dir = bdir, app = "demo", app_processes = 1)
    expect_equal(d2$status[d2$check == "backup"], "ok")
    expect_equal(d2$status[d2$check == "processes"], "ok")
    expect_output(print(d2), "BrassDB doctor")
  })
}
