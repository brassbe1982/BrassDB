# Each test runs once per available engine. SQLite always; PostgreSQL when
# BRASSDB_PG_HOST is set (CI sets it on Ubuntu). Each PostgreSQL test gets
# its own schema, dropped afterwards, so tests never see each other's tables.

test_engines <- function() {
  e <- "sqlite"
  if (nzchar(Sys.getenv("BRASSDB_PG_HOST"))) e <- c(e, "postgres")
  e
}

pg_settings <- function() list(
  host = Sys.getenv("BRASSDB_PG_HOST"),
  port = as.integer(Sys.getenv("BRASSDB_PG_PORT", "5432")),
  dbname = Sys.getenv("BRASSDB_PG_DB", "brassdb_test"),
  user = Sys.getenv("BRASSDB_PG_USER", "postgres"),
  password = Sys.getenv("BRASSDB_PG_PASSWORD")
)

pg_admin <- function(sql) {
  s <- pg_settings()
  con <- do.call(DBI::dbConnect, c(list(RPostgres::Postgres()), s))
  on.exit(DBI::dbDisconnect(con))
  DBI::dbExecute(con, "SET client_min_messages = warning")
  DBI::dbExecute(con, sql)
}

# A config for `engine` with a fresh database: a temp file, or a new schema
test_config <- function(engine, env = parent.frame(), ...) {
  if (engine == "sqlite") {
    path <- tempfile("brassdb-test-", fileext = ".db")
    withr::defer(unlink(paste0(path, c("", "-wal", "-shm"))), envir = env)
    return(BrassDB::brass_config("sqlite", path = path, ...))
  }
  schema <- paste0("t_", paste(sample(c(letters, 0:9), 12, TRUE), collapse = ""))
  pg_admin(paste("CREATE SCHEMA", schema))
  withr::defer(pg_admin(paste("DROP SCHEMA", schema, "CASCADE")), envir = env)
  s <- pg_settings()
  cfg <- BrassDB::brass_config("postgres", host = s$host, port = s$port, dbname = s$dbname,
                               user = s$user, password = s$password,
                               options = paste0("-c search_path=", schema), ...)
  attr(cfg, "schema") <- schema
  cfg
}

local_pool <- function(engine, env = parent.frame(), name = "default", ...) {
  cfg <- test_config(engine, env = env, ...)
  BrassDB::brass_pool(cfg, name = name, replace = TRUE)
  withr::defer(BrassDB::brass_close(name), envir = env)
  cfg
}

id_col <- function(engine) {
  if (engine == "sqlite") "id INTEGER PRIMARY KEY AUTOINCREMENT" else "id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY"
}

