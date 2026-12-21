for (engine in test_engines()) {

  test_that(paste0("[", engine, "] a non-retryable error is not retried"), {
    local_pool(engine)
    brass_execute(sprintf("CREATE TABLE t (%s, v INTEGER NOT NULL)", id_col(engine)))
    runs <- 0
    expect_error(brass_transaction(function() { runs <<- runs + 1; brass_execute("INSERT INTO t (v) VALUES (NULL)") }),
                 class = "brassdb_constraint")
    expect_equal(runs, 1)
    expect_equal(brass_metrics()$retries, 0L)
  })
}

if ("postgres" %in% test_engines()) {
  test_that("[postgres] deadlock (40P01) and serialization (40001) failures are retried, then succeed", {
    local_pool("postgres", retry_base_ms = 1)
    brass_execute(sprintf("CREATE TABLE t (%s, v INTEGER)", id_col("postgres")))
    for (state in c("40P01", "40001")) {
      runs <- 0
      res <- brass_transaction(function() {
        runs <<- runs + 1
        brass_execute("INSERT INTO t (v) VALUES (?)", list(runs))
        if (runs < 3) brass_execute(sprintf("DO $$ BEGIN RAISE EXCEPTION 'simulated' USING ERRCODE = '%s'; END $$", state))
        "ok"
      })
      expect_equal(res, "ok")
      expect_equal(runs, 3)
    }
    # only the attempt that committed left a row
    expect_equal(brass_query("SELECT v FROM t ORDER BY id")$v, c(3L, 3L))
    expect_equal(brass_metrics()$retries, 4L)
    expect_match(brass_metrics()$error_classes, "brassdb_deadlock=2")
  })

  test_that("[postgres] retries stop at max_retries and the error keeps its class", {
    local_pool("postgres", retry_base_ms = 1, max_retries = 2)
    runs <- 0
    expect_error(brass_transaction(function() {
      runs <<- runs + 1
      brass_execute("DO $$ BEGIN RAISE EXCEPTION 'simulated' USING ERRCODE = '40001'; END $$")
    }), class = "brassdb_serialization")
    expect_equal(runs, 3)
  })

  test_that("[postgres] a lost connection is classed as such, and a read is tried once more", {
    local_pool("postgres", pool_min = 1, pool_max = 1)
    brass_execute(sprintf("CREATE TABLE t (%s, v INTEGER)", id_col("postgres")))
    kill <- function() {
      pid <- brass_query("SELECT pg_backend_pid() AS p")$p
      pg_admin(sprintf("SELECT pg_terminate_backend(%d)", pid))
      Sys.sleep(0.2)
    }
    kill()
    expect_equal(brass_query("SELECT 1 AS ok")$ok, 1L)            # the read went through on a new connection
    expect_gte(brass_metrics()$retries, 1L)
    kill()
    # a write is not repeated: it may have been applied before the link dropped
    expect_error(brass_execute("INSERT INTO t (v) VALUES (1)"), class = "brassdb_connection")
    expect_equal(brass_execute("INSERT INTO t (v) VALUES (2)"), 1)
    expect_equal(brass_query("SELECT v FROM t")$v, 2L)
  })

  test_that("[postgres] connection messages and server-shutdown states map to brassdb_connection", {
    f <- BrassDB:::classify_error
    expect_equal(f(simpleError("Failed to prepare query : SSL connection has been closed unexpectedly"), "postgres"), "brassdb_connection")
    expect_equal(f(simpleError("server closed the connection unexpectedly"), "postgres"), "brassdb_connection")
    expect_equal(f(structure(class = c("error", "condition"), list(message = "x", sqlstate = "57P01")), "postgres"), "brassdb_connection")
  })

  test_that("[postgres] a statement timeout raises brassdb_timeout", {
    local_pool("postgres", statement_timeout_ms = 100)
    expect_error(brass_query("SELECT pg_sleep(1)"), class = "brassdb_timeout")
  })
}

test_that("[sqlite] a busy database is retried until the other writer lets go", {
  skip_on_cran()
  skip_if_not_installed("callr")
  cfg <- local_pool("sqlite", busy_timeout_ms = 50, max_retries = 6, retry_base_ms = 100)
  brass_execute("CREATE TABLE t (id INTEGER PRIMARY KEY, v INTEGER)")
  ready <- tempfile()
  holder <- callr::r_bg(function(path, ready) {
    con <- DBI::dbConnect(RSQLite::SQLite(), path)
    DBI::dbExecute(con, "BEGIN IMMEDIATE")
    DBI::dbExecute(con, "INSERT INTO t (v) VALUES (0)")
    file.create(ready)
    Sys.sleep(1)
    DBI::dbExecute(con, "COMMIT")
    DBI::dbDisconnect(con)
  }, args = list(path = cfg$path, ready = ready))
  for (i in 1:100) { if (file.exists(ready)) break; Sys.sleep(0.05) }
  expect_true(file.exists(ready))
  brass_transaction(function() brass_execute("INSERT INTO t (v) VALUES (1)"))
  holder$wait()
  expect_equal(sort(brass_query("SELECT v FROM t")$v), c(0L, 1L))
  expect_gte(brass_metrics()$retries, 1L)
})
