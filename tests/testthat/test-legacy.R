test_that("brass_connect() pools connections per SQLite file, and release is safe", {
  path <- withr::local_tempfile(fileext = ".db")
  withr::defer(brass_close_path(path))
  withr::local_options(brassdb.sqlite_defaults = list(foreign_keys = FALSE, pool_max = 3))
  con <- brass_connect(path)
  expect_s4_class(con, "SQLiteConnection")
  expect_equal(DBI::dbGetQuery(con, "PRAGMA foreign_keys")[[1]], 0L)      # legacy default kept
  expect_equal(tolower(DBI::dbGetQuery(con, "PRAGMA journal_mode")[[1]]), "wal")
  DBI::dbExecute(con, "CREATE TABLE t (v INTEGER)")
  brass_release(con)
  expect_silent(brass_release(con))                                      # second release: no-op
  name <- brass_pool_for(path)
  expect_match(name, "^sqlite:")
  expect_equal(brass_metrics(name)$connections_taken, 0)
  # the same physical connection comes back from the pool
  con2 <- brass_connect(path)
  expect_equal(DBI::dbGetQuery(con2, "SELECT COUNT(*) AS n FROM t")$n, 0)
  brass_release(con2)
})

test_that("a connection released mid-transaction is rolled back", {
  path <- withr::local_tempfile(fileext = ".db")
  withr::defer(brass_close_path(path))
  con <- brass_connect(path)
  DBI::dbExecute(con, "CREATE TABLE t (v INTEGER)")
  DBI::dbBegin(con)
  DBI::dbExecute(con, "INSERT INTO t VALUES (1)")
  brass_release(con)
  con <- brass_connect(path)
  expect_false(RSQLite::sqliteIsTransacting(con))
  expect_equal(DBI::dbGetQuery(con, "SELECT COUNT(*) AS n FROM t")$n, 0)
  brass_release(con)
  expect_match(brass_metrics(brass_pool_for(path))$error_classes, "brassdb_released_in_transaction=1")
})

test_that("inside brass_transaction, brass_connect returns the transaction's connection", {
  path <- withr::local_tempfile(fileext = ".db")
  withr::defer(brass_close_path(path))
  p <- brass_pool_for(path)
  brass_execute("CREATE TABLE t (v INTEGER)", pool = p)
  brass_transaction(function(txc) {
    con <- brass_connect(path)
    expect_identical(con, txc)
    DBI::dbExecute(con, "INSERT INTO t VALUES (1)")
    brass_release(con)                                                   # leaves the transaction open
    expect_true(brass_in_transaction(p))
    brass_execute("INSERT INTO t VALUES (2)", pool = p)
  }, pool = p)
  expect_equal(brass_query("SELECT COUNT(*) AS n FROM t", pool = p)$n, 2)
})

test_that("brass_release() disconnects an ordinary connection", {
  con <- DBI::dbConnect(RSQLite::SQLite(), ":memory:")
  brass_release(con)
  expect_false(DBI::dbIsValid(con))
})

test_that("pool timers stay off the global later loop (shiny::testServer waits for it to empty)", {
  path <- tempfile(fileext = ".db")
  on.exit(brass_close_path(path), add = TRUE)
  con <- brass_connect(path)
  DBI::dbGetQuery(con, "SELECT 1")
  brass_release(con)
  name <- brass_pool_for(path)
  brass_query("SELECT 1 AS one", pool = name)
  expect_true(later::loop_empty())
})

test_that("a garbage collection does not close an open path pool", {
  path <- tempfile(fileext = ".db")
  on.exit(brass_close_path(path), add = TRUE)
  con <- brass_connect(path); brass_release(con)
  invisible(gc()); invisible(gc())
  expect_true(brass_pool_for(path) %in% brass_pools())
  con <- brass_connect(path)
  expect_equal(DBI::dbGetQuery(con, "SELECT 1 AS one")$one, 1)
  brass_release(con)
})

test_that("R exits without pool's 'deleted before being returned' warning", {
  skip_if_not_installed("callr")
  res <- callr::rscript_process$new(callr::rscript_process_options(
    script = local({ f <- tempfile(fileext = ".R")
      writeLines(c('p <- tempfile(fileext = ".db")', 'con <- BrassDB::brass_connect(p)', 'BrassDB::brass_release(con)'), f); f }),
    stderr = "|", stdout = "|"))
  res$wait(30000)
  expect_false(any(grepl("deleted before being returned", res$read_all_error_lines())))
})

legacy_db <- function(env = parent.frame()) {
  path <- tempfile(fileext = ".db")
  withr::defer(brass_close_path(path), envir = env)
  con <- brass_connect(path)
  DBI::dbExecute(con, "CREATE TABLE t (v INTEGER)")
  brass_release(con)
  path
}
n_rows <- function(path) { con <- brass_connect(path); on.exit(brass_release(con)); DBI::dbGetQuery(con, "SELECT COUNT(*) AS n FROM t")$n }

test_that("brass_with_transaction commits, and helpers that connect join it", {
  path <- legacy_db()
  con <- brass_connect(path)
  helper <- function() { c2 <- brass_connect(path); on.exit(brass_release(c2)); DBI::dbExecute(c2, "INSERT INTO t VALUES (2)") }
  out <- brass_with_transaction(con, { DBI::dbExecute(con, "INSERT INTO t VALUES (1)"); helper(); "done" })
  expect_equal(out, "done")
  expect_false(RSQLite::sqliteIsTransacting(con))
  brass_release(con)
  expect_equal(n_rows(path), 2)
})

test_that("brass_with_transaction rolls back everything, joined work included", {
  path <- legacy_db()
  con <- brass_connect(path); on.exit(brass_release(con))
  helper <- function() { c2 <- brass_connect(path); on.exit(brass_release(c2)); DBI::dbExecute(c2, "INSERT INTO t VALUES (2)") }
  expect_error(brass_with_transaction(con, { DBI::dbExecute(con, "INSERT INTO t VALUES (1)"); helper(); stop("boom") }), "boom")
  expect_equal(n_rows(path), 0)
  # the pool is usable afterwards and a new connection is not stuck in the transaction
  expect_false(brass_in_transaction(brass_pool_for(path)))
})

test_that("nested brass_with_transaction is a savepoint", {
  path <- legacy_db()
  con <- brass_connect(path); on.exit(brass_release(con))
  brass_with_transaction(con, {
    DBI::dbExecute(con, "INSERT INTO t VALUES (1)")
    try(brass_with_transaction(con, { DBI::dbExecute(con, "INSERT INTO t VALUES (2)"); stop("inner") }), silent = TRUE)
  })
  expect_equal(n_rows(path), 1)
})

test_that("brass_begin / commit / rollback, and release without either rolls back", {
  path <- legacy_db()
  con <- brass_connect(path)
  brass_begin(con); DBI::dbExecute(con, "INSERT INTO t VALUES (1)"); brass_commit(con)
  brass_begin(con); DBI::dbExecute(con, "INSERT INTO t VALUES (2)"); brass_rollback(con)
  expect_equal(n_rows(path), 1)
  brass_begin(con); DBI::dbExecute(con, "INSERT INTO t VALUES (3)")
  j <- brass_connect(path); expect_identical(j, con); brass_release(j)     # a joiner does not end it
  expect_true(RSQLite::sqliteIsTransacting(con))
  brass_release(con)                                                       # the owner does
  expect_false(brass_in_transaction(brass_pool_for(path)))
  expect_equal(n_rows(path), 1)
})

test_that("a second writer waits for BEGIN IMMEDIATE instead of failing", {
  skip_if_not_installed("callr")
  path <- legacy_db()
  con <- brass_connect(path); on.exit(brass_release(con))
  bg <- callr::r_bg(function(path) {
    con <- BrassDB::brass_connect(path)
    BrassDB::brass_with_transaction(con, { DBI::dbExecute(con, "INSERT INTO t VALUES (1)"); Sys.sleep(1.5) })
    BrassDB::brass_release(con)
    TRUE
  }, args = list(path = path))
  Sys.sleep(0.8)
  t0 <- Sys.time()
  brass_with_transaction(con, DBI::dbExecute(con, "INSERT INTO t VALUES (2)"))
  bg$wait(10000)
  expect_true(bg$get_result())
  expect_equal(n_rows(path), 2)
})

test_that("one SQLite file gets one pool, before and after it exists and in any letter case on Windows", {
  dir <- withr::local_tempdir()
  path <- file.path(dir, "CaseTest.db")
  before <- brass_pool_for(path)
  withr::defer(brass_close_path(path))
  brass_execute("CREATE TABLE t (v INTEGER)", pool = before)
  expect_true(file.exists(path))
  expect_identical(brass_pool_for(path), before)
  expect_identical(brass_pool_for(file.path(dir, ".", "CaseTest.db")), before)
  skip_on_os(c("mac", "linux", "solaris"))
  expect_identical(brass_pool_for(file.path(dir, "casetest.db")), before)
  expect_identical(brass_pool_for(toupper(path)), before)
})
