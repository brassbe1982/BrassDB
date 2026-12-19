#' Build a BrassDB configuration
#'
#' Collects connection settings, pool limits and engine defaults in one object.
#' Every argument falls back to an environment variable, so secrets stay out of
#' code and out of git: `BRASSDB_ENGINE`, `BRASSDB_PATH` (SQLite file),
#' `BRASSDB_PG_HOST`, `BRASSDB_PG_PORT`, `BRASSDB_PG_DB`, `BRASSDB_PG_USER`,
#' `BRASSDB_PG_PASSWORD`, `BRASSDB_POOL_MAX`, `BRASSDB_CHECKOUT_TIMEOUT`.
#'
#' A settings file in DCF format (`key: value` lines, as in a DESCRIPTION
#' file) can be given with `file`, or with the `BRASSDB_CONFIG` variable. Keep
#' that file outside git. Values passed as arguments win over the file, and the
#' file wins over environment variables.
#'
#' @param engine `"sqlite"` or `"postgres"`.
#' @param path SQLite database file. Use `":memory:"` only for tests.
#' @param host,port,dbname,user,password PostgreSQL connection settings.
#' @param pool_min,pool_max Smallest and largest number of open connections.
#' @param checkout_timeout Seconds to wait for a free connection before raising
#'   `brassdb_pool_exhausted`.
#' @param idle_timeout Seconds an idle connection above `pool_min` stays open.
#' @param busy_timeout_ms SQLite: milliseconds to wait on a locked database.
#' @param journal_mode SQLite journal mode, `"WAL"` by default.
#' @param foreign_keys SQLite: enforce foreign keys.
#' @param synchronous SQLite synchronous setting, `"NORMAL"` by default (safe with WAL).
#' @param statement_timeout_ms,lock_timeout_ms,idle_in_transaction_timeout_ms
#'   PostgreSQL session timeouts. `0` disables one.
#' @param application_name PostgreSQL application name, shown in `pg_stat_activity`.
#' @param max_retries Retries of a transaction or statement after a busy,
#'   deadlock or serialization error.
#' @param retry_base_ms Base delay of the exponential backoff between retries.
#' @param audit_table Table that [brass_audit()] writes to.
#' @param sqlite_compat PostgreSQL: serve SQL written for SQLite. Connections
#'   rewrite it on the fly (placeholders, `INSERT OR IGNORE`, `PRAGMA
#'   table_info`, case-insensitive `LIKE`, quoted aliases, SQLite DDL types)
#'   and find SQLite's date and string functions in the `brass_compat` schema,
#'   installed by [brass_install_sqlite_compat()]. For porting apps written for
#'   SQLite; see [brass_sqlite_sql()].
#' @param schema PostgreSQL: schema that holds the app's tables (first on the
#'   `search_path`), `"public"` by default.
#' @param local_tz Time zone of SQLite's `'localtime'` modifier under
#'   `sqlite_compat`, `"UTC"` by default.
#' @param clinic_id The clinic (site) this pool works for; see
#'   [brass_with_clinic()]. On PostgreSQL every connection sets
#'   `brass.clinic_id` to it. `NULL` (default) sets none.
#' @param backup_user,backup_password PostgreSQL: the login [brass_backup()]
#'   runs `pg_dump` as. Tables with clinic scoping (row-level security) need a
#'   login that bypasses it (`BYPASSRLS`), or the dump fails rather than miss
#'   rows. `NULL` (default): the pool's own login.
#' @param write_lock How write transactions are ordered on PostgreSQL.
#'   `"database"`: every write transaction takes one database-wide advisory
#'   lock, so writers run one at a time as under SQLite's `BEGIN IMMEDIATE`.
#'   Safe for code written for SQLite (for example numbering with
#'   `MAX() + 1`), but writers queue. `"none"`: PostgreSQL's own row locks
#'   only, so writers run side by side; use [brass_lock()] or
#'   [brass_next_number()] where order matters, and
#'   [brass_scan_serial_patterns()] to find those places. Default:
#'   `"database"` when `sqlite_compat` is on, else `"none"`. Ignored on SQLite.
#' @param file Optional DCF settings file.
#' @param ... Further PostgreSQL connection arguments passed to [RPostgres::Postgres()]
#'   connections, such as `sslmode`.
#' @return An object of class `brass_config`.
#' @export
#' @examples
#' cfg <- brass_config("sqlite", path = tempfile(fileext = ".db"))
#' cfg
brass_config <- function(engine = NULL, path = NULL,
                         host = NULL, port = NULL, dbname = NULL, user = NULL, password = NULL,
                         pool_min = NULL, pool_max = NULL, checkout_timeout = NULL, idle_timeout = NULL,
                         busy_timeout_ms = NULL, journal_mode = NULL, foreign_keys = NULL, synchronous = NULL,
                         statement_timeout_ms = NULL, lock_timeout_ms = NULL,
                         idle_in_transaction_timeout_ms = NULL, application_name = NULL,
                         max_retries = NULL, retry_base_ms = NULL, audit_table = NULL,
                         sqlite_compat = NULL, schema = NULL, local_tz = NULL,
                         clinic_id = NULL, backup_user = NULL, backup_password = NULL,
                         write_lock = NULL, file = NULL, ...) {
  given <- list(engine = engine, path = path, host = host, port = port, dbname = dbname,
                user = user, password = password, pool_min = pool_min, pool_max = pool_max,
                checkout_timeout = checkout_timeout, idle_timeout = idle_timeout,
                busy_timeout_ms = busy_timeout_ms, journal_mode = journal_mode,
                foreign_keys = foreign_keys, synchronous = synchronous,
                statement_timeout_ms = statement_timeout_ms, lock_timeout_ms = lock_timeout_ms,
                idle_in_transaction_timeout_ms = idle_in_transaction_timeout_ms,
                application_name = application_name, max_retries = max_retries,
                retry_base_ms = retry_base_ms, audit_table = audit_table,
                sqlite_compat = sqlite_compat, schema = schema, local_tz = local_tz,
                clinic_id = clinic_id, backup_user = backup_user, backup_password = backup_password,
                write_lock = write_lock)
  given <- given[!vapply(given, is.null, logical(1))]

  file <- file %||% env_or_null("BRASSDB_CONFIG")
  from_file <- if (!is.null(file)) read_config_file(file) else list()

  env <- list(engine = "BRASSDB_ENGINE", path = "BRASSDB_PATH", host = "BRASSDB_PG_HOST",
              port = "BRASSDB_PG_PORT", dbname = "BRASSDB_PG_DB", user = "BRASSDB_PG_USER",
              password = "BRASSDB_PG_PASSWORD", pool_max = "BRASSDB_POOL_MAX",
              checkout_timeout = "BRASSDB_CHECKOUT_TIMEOUT", clinic_id = "BRASSDB_CLINIC_ID",
              backup_user = "BRASSDB_PG_BACKUP_USER", backup_password = "BRASSDB_PG_BACKUP_PASSWORD",
              write_lock = "BRASSDB_WRITE_LOCK")
  from_env <- lapply(env, env_or_null)
  from_env <- from_env[!vapply(from_env, is.null, logical(1))]

  defaults <- list(
    engine = "sqlite", path = NULL, host = "localhost", port = 5432L, dbname = NULL,
    user = NULL, password = NULL, pool_min = 1L, pool_max = 10L, checkout_timeout = 5,
    idle_timeout = 60, busy_timeout_ms = 5000L, journal_mode = "WAL", foreign_keys = TRUE,
    synchronous = "NORMAL", statement_timeout_ms = 30000L, lock_timeout_ms = 10000L,
    idle_in_transaction_timeout_ms = 60000L, application_name = "BrassDB",
    max_retries = 3L, retry_base_ms = 25, audit_table = "brass_audit_log",
    sqlite_compat = FALSE, schema = "public", local_tz = "UTC"
  )
  cfg <- utils::modifyList(defaults, from_env)
  cfg <- utils::modifyList(cfg, from_file)
  cfg <- utils::modifyList(cfg, given)
  cfg$extra <- list(...)

  cfg$engine <- match.arg(tolower(cfg$engine), c("sqlite", "postgres"))
  int_fields <- c("port", "pool_min", "pool_max", "busy_timeout_ms", "statement_timeout_ms",
                  "lock_timeout_ms", "idle_in_transaction_timeout_ms", "max_retries")
  for (f in int_fields) cfg[[f]] <- as.integer(cfg[[f]])
  for (f in c("checkout_timeout", "idle_timeout", "retry_base_ms")) cfg[[f]] <- as.numeric(cfg[[f]])
  cfg$foreign_keys <- as.logical(cfg$foreign_keys)
  cfg$sqlite_compat <- isTRUE(as.logical(cfg$sqlite_compat))
  if (!is.null(cfg$clinic_id)) cfg$clinic_id <- check_clinic_id(cfg$clinic_id)
  # left NULL when not given: write_lock_of() then follows sqlite_compat,
  # even if a caller changes sqlite_compat on the object afterwards
  if (!is.null(cfg$write_lock) && !cfg$write_lock %in% c("database", "none"))
    brass_abort("Invalid BrassDB configuration: `write_lock` must be \"database\" or \"none\".", class = "brassdb_config")
  validate_config(cfg)
  structure(cfg, class = "brass_config")
}

validate_config <- function(cfg) {
  bad <- function(msg) brass_abort(paste("Invalid BrassDB configuration:", msg), class = "brassdb_config")
  if (cfg$engine == "sqlite" && (is.null(cfg$path) || !nzchar(cfg$path)))
    bad("engine 'sqlite' needs `path` (or BRASSDB_PATH).")
  if (cfg$engine == "postgres" && (is.null(cfg$dbname) || !nzchar(cfg$dbname)))
    bad("engine 'postgres' needs `dbname` (or BRASSDB_PG_DB).")
  if (is.na(cfg$pool_max) || cfg$pool_max < 1) bad("`pool_max` must be at least 1.")
  if (is.na(cfg$pool_min) || cfg$pool_min < 0 || cfg$pool_min > cfg$pool_max)
    bad("`pool_min` must be between 0 and `pool_max`.")
  if (is.na(cfg$checkout_timeout) || cfg$checkout_timeout < 0) bad("`checkout_timeout` must be >= 0.")
  if (is.na(cfg$max_retries) || cfg$max_retries < 0) bad("`max_retries` must be >= 0.")
  if (!grepl("^[A-Za-z_][A-Za-z0-9_.]*$", cfg$audit_table)) bad("`audit_table` must be a plain table name.")
  if (!grepl("^[A-Za-z_][A-Za-z0-9_]*$", cfg$schema)) bad("`schema` must be a plain schema name.")
  invisible(TRUE)
}

read_config_file <- function(file) {
  if (!file.exists(file)) brass_abort(paste("BrassDB settings file not found:", file), class = "brassdb_config")
  d <- read.dcf(file, all = TRUE)
  if (nrow(d) != 1) brass_abort("BrassDB settings file must hold one record.", class = "brassdb_config")
  as.list(d[1, , drop = TRUE])
}

env_or_null <- function(name) {
  v <- Sys.getenv(name, unset = NA)
  if (is.na(v) || !nzchar(v)) NULL else v
}

`%||%` <- function(x, y) if (is.null(x)) y else x

# "database": one advisory lock per write transaction; "none": row locks only
write_lock_of <- function(cfg) cfg$write_lock %||% (if (isTRUE(cfg$sqlite_compat)) "database" else "none")

#' @export
print.brass_config <- function(x, ...) {
  shown <- unclass(x)
  if (!is.null(shown$password)) shown$password <- "<hidden>"
  if (!is.null(shown$backup_password)) shown$backup_password <- "<hidden>"
  shown$extra <- NULL
  cat("<brass_config>", shown$engine, "\n")
  keys <- setdiff(names(shown), "engine")
  keys <- keys[!vapply(shown[keys], is.null, logical(1))]
  for (k in keys) cat(sprintf("  %-31s %s\n", k, format(shown[[k]])))
  invisible(x)
}
