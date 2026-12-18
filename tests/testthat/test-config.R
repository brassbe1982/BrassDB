test_that("config reads arguments, environment and a settings file in that order", {
  withr::local_envvar(BRASSDB_ENGINE = "sqlite", BRASSDB_PATH = "env.db", BRASSDB_POOL_MAX = "7")
  cfg <- brass_config()
  expect_equal(cfg$path, "env.db")
  expect_equal(cfg$pool_max, 7L)
  f <- withr::local_tempfile(fileext = ".dcf")
  writeLines(c("path: file.db", "pool_max: 4", "busy_timeout_ms: 1000"), f)
  cfg <- brass_config(file = f)
  expect_equal(cfg$path, "file.db")
  expect_equal(cfg$pool_max, 4L)
  expect_equal(cfg$busy_timeout_ms, 1000L)
  cfg <- brass_config(file = f, pool_max = 2)
  expect_equal(cfg$pool_max, 2L)
})

test_that("invalid configurations raise brassdb_config", {
  withr::local_envvar(BRASSDB_PATH = NA, BRASSDB_PG_DB = NA, BRASSDB_CONFIG = NA, BRASSDB_ENGINE = NA)
  expect_error(brass_config("sqlite"), class = "brassdb_config")
  expect_error(brass_config("postgres"), class = "brassdb_config")
  expect_error(brass_config("sqlite", path = "x.db", pool_max = 0), class = "brassdb_config")
  expect_error(brass_config("sqlite", path = "x.db", pool_min = 5, pool_max = 2), class = "brassdb_config")
  expect_error(brass_config("sqlite", path = "x.db", audit_table = "x; DROP TABLE y"), class = "brassdb_config")
})

test_that("printing hides the password", {
  cfg <- brass_config("postgres", dbname = "d", password = "s3cret")
  out <- capture.output(print(cfg))
  expect_false(any(grepl("s3cret", out)))
  expect_true(any(grepl("<hidden>", out)))
})

test_that("? placeholders become $n outside literals and comments", {
  f <- BrassDB:::to_dollar_placeholders
  expect_equal(f("SELECT * FROM t WHERE a = ? AND b = ?"), "SELECT * FROM t WHERE a = $1 AND b = $2")
  expect_equal(f("SELECT '?' AS q, \"a?\" FROM t WHERE x = ?"), "SELECT '?' AS q, \"a?\" FROM t WHERE x = $1")
  expect_equal(f("SELECT 1 -- why?\nWHERE x = ? /* or ? */ AND y = ?"), "SELECT 1 -- why?\nWHERE x = $1 /* or ? */ AND y = $2")
  expect_equal(f("SELECT 'it''s ?' , ?"), "SELECT 'it''s ?' , $1")
})
