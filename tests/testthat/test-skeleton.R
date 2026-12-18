test_that("the package declares its two version-1 engines", {
  expect_setequal(brass_engines(), c("sqlite", "postgres"))
})

test_that("the SQLite driver is available", {
  con <- DBI::dbConnect(RSQLite::SQLite(), ":memory:")
  on.exit(DBI::dbDisconnect(con))
  expect_equal(DBI::dbGetQuery(con, "SELECT 1 AS x")$x, 1L)
})

test_that("the PostgreSQL service is reachable when CI provides one", {
  skip_if_not(nzchar(Sys.getenv("BRASSDB_PG_HOST")), "no PostgreSQL service configured")
  con <- DBI::dbConnect(
    RPostgres::Postgres(),
    host = Sys.getenv("BRASSDB_PG_HOST"),
    port = as.integer(Sys.getenv("BRASSDB_PG_PORT", "5432")),
    dbname = Sys.getenv("BRASSDB_PG_DB", "brassdb_test"),
    user = Sys.getenv("BRASSDB_PG_USER", "postgres"),
    password = Sys.getenv("BRASSDB_PG_PASSWORD")
  )
  on.exit(DBI::dbDisconnect(con))
  expect_equal(DBI::dbGetQuery(con, "SELECT 1 AS x")$x, 1L)
})
