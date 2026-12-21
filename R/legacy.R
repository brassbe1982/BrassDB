#' Pooled connections for legacy code
#'
#' The transition API for an app that still calls DBI directly. Replace
#' `dbConnect(RSQLite::SQLite(), db_path)` with `brass_connect(db_path)` and
#' `dbDisconnect(con)` with `brass_release(con)`: the code keeps its DBI
#' calls, and the connection now comes from a bounded pool with the engine
#' defaults applied.
#'
#' `brass_connect()` accepts a pool name, or the path of a SQLite file. For a
#' path, it opens (once) a pool registered under `"sqlite:<normalised path>"`,
#' configured from `options(brassdb.sqlite_defaults = list(...))`, a list of
#' [brass_config()] arguments. Foreign keys stay off by default on these pools,
#' as they were for the legacy code (SQLite's own default).
#'
#' `brass_release()` is safe to call more than once, and on a connection that
#' did not come from a pool (it then disconnects it). A connection released
#' with an open transaction is rolled back first, so the next user never
#' inherits half a transaction.
#'
#' Inside [brass_transaction()] on the same pool, `brass_connect()` returns the
#' transaction's connection and `brass_release()` leaves it alone.
#'
#' @param x A pool name, or a SQLite file path.
#' @param con A connection from `brass_connect()`.
#' @return `brass_connect()`: a DBI connection. `brass_release()`: `TRUE` invisibly.
#' @export
#' @examples
#' path <- tempfile(fileext = ".db")
#' con <- brass_connect(path)
#' DBI::dbExecute(con, "CREATE TABLE t (v INTEGER)")
#' brass_release(con)
#' brass_release(con)  # a second release does nothing
#' brass_close_path(path)
brass_connect <- function(x = "default") {
  ctx <- legacy_ctx(x)
  if (!is.null(ctx$tx_con)) {
    # join the open transaction; brass_release() of this handle leaves it open
    ctx$tx_refs <- (if (is.null(ctx$tx_refs)) 0L else ctx$tx_refs) + 1L
    return(ctx$tx_con)
  }
  con <- checkout(ctx)
  key <- conn_key(con)
  .brass$legacy[[key]] <- ctx$name
  .brass$released[[key]] <- NULL
  if (isTRUE(getOption("brassdb.track_connections", FALSE))) {
    calls <- utils::head(sys.calls(), -1L)
    heads <- vapply(calls, function(cl) { f <- cl[[1]]; if (is.name(f) || is.call(f) && identical(f[[1]], as.name("::"))) paste(deparse(f), collapse = "") else "<fn>" }, "")
    heads <- heads[!heads %in% c("<fn>", "tryCatch", "tryCatchList", "tryCatchOne", "doTryCatch", "withCallingHandlers", "force", "eval", "isolate")]
    .brass$where[[key]] <- list(pool = ctx$name, since = Sys.time(),
                                caller = if (length(heads)) paste(utils::tail(heads, 4L), collapse = " > ") else "<top level>")
  }
  con
}

#' Connections checked out with brass_connect() and not yet released
#'
#' A leak finder for the move to pooled connections. With
#' `options(brassdb.track_connections = TRUE)`, [brass_connect()] records the
#' call that asked for each connection; this lists the ones still out.
#'
#' @return A data frame: pool, since, caller.
#' @export
#' @examples
#' old <- options(brassdb.track_connections = TRUE)
#' db <- tempfile(fileext = ".db")
#' con <- brass_connect(db)
#' brass_open_connections()
#' brass_release(con)
#' brass_open_connections()
#' brass_close_path(db)
#' options(old)
brass_open_connections <- function() {
  keys <- intersect(names(.brass$where), names(.brass$legacy))
  if (!length(keys)) return(data.frame(pool = character(), since = as.POSIXct(character()), caller = character()))
  w <- .brass$where[keys]
  data.frame(pool = vapply(w, `[[`, "", "pool"),
             since = do.call(c, lapply(w, `[[`, "since")),
             caller = vapply(w, `[[`, "", "caller"), row.names = NULL)
}

#' @rdname brass_connect
#' @export
brass_release <- function(con) {
  if (is.null(con)) return(invisible(TRUE))
  key <- tryCatch(conn_key(con), error = function(e) NULL)
  name <- if (is.null(key)) NULL else .brass$legacy[[key]]
  # the connection of an open transaction
  for (ctx in .brass$pools) if (!is.null(ctx$tx_con) && identical(ctx$tx_con, con)) {
    refs <- if (is.null(ctx$tx_refs)) 0L else ctx$tx_refs
    if (refs > 0L) { ctx$tx_refs <- refs - 1L; return(invisible(TRUE)) }   # a joiner lets go
    # the owner of a brass_begin() transaction releases it without commit or
    # rollback (an error path): roll back, so the next user starts clean
    if (identical(ctx$tx_kind, "begin")) {
      end_legacy_tx(ctx, con, "ROLLBACK")
      metrics_error(ctx$name, "brassdb_released_in_transaction")
      break
    }
    return(invisible(TRUE))
  }
  if (is.null(name)) {
    # not ours: an ordinary connection, or one already released
    if (!is.null(key) && isTRUE(.brass$released[[key]])) return(invisible(TRUE))
    if (inherits(con, "DBIConnection") && tryCatch(DBI::dbIsValid(con), error = function(e) FALSE)) DBI::dbDisconnect(con)
    return(invisible(TRUE))
  }
  ctx <- .brass$pools[[name]]
  .brass$legacy[[key]] <- NULL
  .brass$where[[key]] <- NULL
  if (is.null(ctx)) return(invisible(TRUE))
  if (identical(ctx$tx_con, con)) return(invisible(TRUE))
  if (in_open_transaction(con)) {
    try(DBI::dbExecute(con, "ROLLBACK"), silent = TRUE)
    metrics_error(ctx$name, "brassdb_released_in_transaction")
  }
  .brass$released[[key]] <- TRUE
  pool_return(ctx, con)
  invisible(TRUE)
}

#' Pool name for a SQLite file
#'
#' Opens the pool for `path` if needed and returns its name, for use as the
#' `pool` argument of [brass_query()], [brass_transaction()] and the others.
#'
#' @param path SQLite file path.
#' @return The pool name.
#' @export
#' @examples
#' db <- tempfile(fileext = ".db")
#' con <- brass_connect(db)
#' brass_pool_for(db)
#' brass_release(con)
#' brass_close_path(db)
brass_pool_for <- function(path) legacy_ctx(path)$name

#' Close the pool of a SQLite file
#'
#' Call before replacing or deleting the file itself.
#'
#' @param path SQLite file path.
#' @return `TRUE` invisibly.
#' @export
#' @examples
#' db <- tempfile(fileext = ".db")
#' con <- brass_connect(db)
#' brass_release(con)
#' brass_close_path(db)
brass_close_path <- function(path) {
  name <- path_pool_name(path)
  for (k in names(.brass$legacy)) if (identical(.brass$legacy[[k]], name)) .brass$legacy[[k]] <- NULL
  brass_close(name)
}

path_pool_name <- function(path) {
  # A file that exists is normalised whole. One that does not exist yet is
  # normalised through its folder: on Windows normalizePath() expands short
  # names such as RUNNER~1 only for paths that exist, so the file would get a
  # second pool name once created. Windows file names ignore letter case, so
  # the name does too: one file, one pool.
  p <- if (file.exists(path)) normalizePath(path, winslash = "/", mustWork = FALSE)
       else file.path(normalizePath(dirname(path), winslash = "/", mustWork = FALSE), basename(path))
  if (.Platform$OS.type == "windows") p <- tolower(p)
  paste0(if (is.null(getOption("brassdb.sqlite_to_postgres"))) "sqlite:" else "pgfile:", p)
}

legacy_ctx <- function(x) {
  if (inherits(x, "environment")) return(get_ctx(x))
  if (!is.null(.brass$pools[[x]])) return(.brass$pools[[x]])
  if (!is.character(x) || length(x) != 1 || !nzchar(x))
    brass_abort("brass_connect() needs a pool name or a SQLite file path.", class = "brassdb_config")
  redirect <- getOption("brassdb.sqlite_to_postgres")
  if (!is.null(redirect)) return(redirected_ctx(x, redirect))
  name <- path_pool_name(x)
  if (is.null(.brass$pools[[name]])) {
    # Legacy SQLite code was written with SQLite's own default of foreign keys
    # off; keep that unless the app asks otherwise.
    defaults <- utils::modifyList(list(foreign_keys = FALSE), getOption("brassdb.sqlite_defaults", list()))
    cfg <- do.call(brass_config, utils::modifyList(defaults, list(engine = "sqlite", path = x)))
    limit_path_pools()
    brass_pool(cfg, name = name)
  }
  .brass$pools[[name]]
}

# Tests and tools open many short-lived files; keep at most 20 path pools,
# closing the oldest idle ones.
limit_path_pools <- function(max_pools = 20L) {
  names_p <- grep("^(sqlite|pgfile):", names(.brass$pools), value = TRUE)
  if (length(names_p) < max_pools) return(invisible())
  busy <- unique(unlist(.brass$legacy))
  idle <- setdiff(names_p, busy)
  for (n in utils::head(idle, length(names_p) - max_pools + 1L)) brass_close(n)
}

conn_key <- function(con) {
  p <- tryCatch(methods::slot(con, "ptr"), error = function(e) NULL)
  if (is.null(p)) p <- tryCatch(con@conn_ptr, error = function(e) NULL)
  if (is.null(p)) brass_abort("Unsupported connection object.", class = "brassdb_config")
  utils::capture.output(print(p))
}

in_open_transaction <- function(con) {
  if (inherits(con, "SQLiteConnection")) return(isTRUE(tryCatch(RSQLite::sqliteIsTransacting(con), error = function(e) FALSE)))
  FALSE
}

#' Transactions on a legacy connection
#'
#' Drop-in replacements for [DBI::dbWithTransaction()], [DBI::dbBegin()],
#' [DBI::dbCommit()] and [DBI::dbRollback()] on a connection from
#' [brass_connect()].
#'
#' On SQLite the transaction starts with `BEGIN IMMEDIATE`: it takes the write
#' lock at the start and waits up to `busy_timeout_ms` for it, instead of
#' failing with "database is locked" when a read turns into a write.
#'
#' While it is open, [brass_connect()] on the same pool returns this same
#' connection, so helpers that open their own connection (an audit log
#' writer, a posting routine) take part in the transaction instead of waiting
#' on its lock. A nested `brass_with_transaction()` becomes a savepoint.
#'
#' A `brass_begin()` transaction whose connection is released before
#' `brass_commit()` or `brass_rollback()` is rolled back.
#'
#' @param con A connection from [brass_connect()]. Other DBI connections work
#'   too, without the pooling behaviour.
#' @param code Code to run; its value is returned. As with
#'   [DBI::dbWithTransaction()], it is evaluated in the calling environment.
#' @param sqlite_mode `"immediate"` (default) or `"deferred"`.
#' @return `brass_with_transaction()`: the value of `code`. The others: `TRUE` invisibly.
#' @export
#' @examples
#' path <- tempfile(fileext = ".db")
#' con <- brass_connect(path)
#' DBI::dbExecute(con, "CREATE TABLE t (v INTEGER)")
#' brass_with_transaction(con, {
#'   DBI::dbExecute(con, "INSERT INTO t VALUES (1)")
#'   inner <- brass_connect(path)          # the same connection
#'   DBI::dbExecute(inner, "INSERT INTO t VALUES (2)")
#'   brass_release(inner)                  # leaves the transaction open
#' })
#' DBI::dbGetQuery(con, "SELECT COUNT(*) AS n FROM t")
#' brass_release(con)
#' brass_close_path(path)
brass_with_transaction <- function(con, code, sqlite_mode = c("immediate", "deferred")) {
  sqlite_mode <- match.arg(sqlite_mode)
  expr <- substitute(code)
  env <- parent.frame()
  run <- function() eval(expr, env)
  ctx <- ctx_of_connection(con)
  if (is.null(ctx)) return(plain_transaction(con, run, sqlite_mode))
  if (!is.null(ctx$tx_con)) {
    if (identical(ctx$tx_con, con)) return(run_savepoint(ctx, run))
    brass_abort(sprintf("Pool '%s' already has a transaction open on another connection; nest the work inside it.", ctx$name),
                class = "brassdb_config")
  }
  start_legacy_tx(ctx, con, "block", sqlite_mode)
  open <- TRUE
  on.exit(if (open) end_legacy_tx(ctx, con, "ROLLBACK"), add = TRUE)
  res <- tryCatch(run(), error = function(e) {
    end_legacy_tx(ctx, con, "ROLLBACK"); open <<- FALSE
    metrics_rollback(ctx$name)
    stop(e)
  })
  commit <- tryCatch(DBI::dbExecute(con, "COMMIT"), error = function(e) e)
  if (inherits(commit, "error")) {
    end_legacy_tx(ctx, con, "ROLLBACK"); open <- FALSE
    metrics_rollback(ctx$name)
    rethrow_classified(commit, ctx, "commit")
  }
  end_legacy_tx(ctx, con, NULL); open <- FALSE
  metrics_commit(ctx$name)
  res
}

#' @rdname brass_with_transaction
#' @export
brass_begin <- function(con, sqlite_mode = c("immediate", "deferred")) {
  sqlite_mode <- match.arg(sqlite_mode)
  ctx <- ctx_of_connection(con)
  if (is.null(ctx)) {
    DBI::dbExecute(con, begin_sql(con, sqlite_mode))
    return(invisible(TRUE))
  }
  if (!is.null(ctx$tx_con))
    brass_abort(sprintf("A transaction is already open on pool '%s'.", ctx$name), class = "brassdb_config")
  start_legacy_tx(ctx, con, "begin", sqlite_mode)
  invisible(TRUE)
}

#' @rdname brass_with_transaction
#' @export
brass_commit <- function(con) {
  ctx <- ctx_of_connection(con)
  if (is.null(ctx) || !identical(ctx$tx_con, con)) { DBI::dbExecute(con, "COMMIT"); return(invisible(TRUE)) }
  r <- tryCatch(DBI::dbExecute(con, "COMMIT"), error = function(e) e)
  if (inherits(r, "error")) {
    end_legacy_tx(ctx, con, "ROLLBACK")
    metrics_rollback(ctx$name)
    rethrow_classified(r, ctx, "commit")
  }
  end_legacy_tx(ctx, con, NULL)
  metrics_commit(ctx$name)
  invisible(TRUE)
}

#' @rdname brass_with_transaction
#' @export
brass_rollback <- function(con) {
  ctx <- ctx_of_connection(con)
  if (is.null(ctx) || !identical(ctx$tx_con, con)) { DBI::dbExecute(con, "ROLLBACK"); return(invisible(TRUE)) }
  end_legacy_tx(ctx, con, "ROLLBACK")
  metrics_rollback(ctx$name)
  invisible(TRUE)
}

# Code written for SQLite relies on BEGIN IMMEDIATE letting one writer in at a
# time (for example to number invoices with MAX() + 1). On a sqlite_compat
# PostgreSQL pool with write_lock = "database" the same transactions take one
# advisory lock per database, so they keep that guarantee; readers are not
# blocked. write_lock = "none" leaves ordering to row locks, brass_lock() and
# brass_next_number().
compat_immediate_lock <- function(ctx, con, sqlite_mode) {
  if (sqlite_mode == "immediate" && inherits(con, "BrassCompatConnection") &&
      identical(write_lock_of(ctx$config), "database"))
    tx_exec(ctx, con, "SELECT pg_advisory_xact_lock(4242004)")
  invisible(NULL)
}

begin_sql <- function(con, sqlite_mode) {
  if (inherits(con, "SQLiteConnection")) {
    if (sqlite_mode == "immediate") "BEGIN IMMEDIATE" else "BEGIN DEFERRED"
  } else "BEGIN"
}

start_legacy_tx <- function(ctx, con, kind, sqlite_mode) {
  tx_exec(ctx, con, begin_sql(con, sqlite_mode))
  compat_immediate_lock(ctx, con, sqlite_mode)
  ctx$tx_con <- con
  ctx$tx_depth <- 1L
  ctx$tx_refs <- 0L
  ctx$tx_kind <- kind
  invisible()
}

end_legacy_tx <- function(ctx, con, sql) {
  if (!is.null(sql)) try(DBI::dbExecute(con, sql), silent = TRUE)
  ctx$tx_con <- NULL
  ctx$tx_depth <- 0L
  ctx$tx_refs <- 0L
  ctx$tx_kind <- NULL
  invisible()
}

plain_transaction <- function(con, run, sqlite_mode) {
  DBI::dbExecute(con, begin_sql(con, sqlite_mode))
  ok <- FALSE
  on.exit(if (!ok) try(DBI::dbExecute(con, "ROLLBACK"), silent = TRUE), add = TRUE)
  res <- run()
  DBI::dbExecute(con, "COMMIT")
  ok <- TRUE
  res
}

# The pool a brass_connect() connection belongs to, or NULL.
ctx_of_connection <- function(con) {
  for (ctx in .brass$pools) if (!is.null(ctx$tx_con) && identical(ctx$tx_con, con)) return(ctx)
  key <- tryCatch(conn_key(con), error = function(e) NULL)
  name <- if (is.null(key)) NULL else .brass$legacy[[key]]
  if (is.null(name)) NULL else .brass$pools[[name]]
}

# Test harnesses for a port to PostgreSQL: with
# options(brassdb.sqlite_to_postgres = list(config = <postgres brass_config>,
# template = "db_name")), every SQLite path given to brass_connect() gets its
# own PostgreSQL database, created from the template on first use. Code that
# copies a fixture file to a temporary path and opens it then gets a fresh
# PostgreSQL copy of the fixture instead.
redirected_ctx <- function(path, redirect) {
  name <- path_pool_name(path)
  if (!is.null(.brass$pools[[name]])) return(.brass$pools[[name]])
  cfg <- redirect$config
  db <- paste0("brass_t_", substr(digest_text(name), 1, 20))
  admin <- DBI::dbConnect(RPostgres::Postgres(), host = cfg$host, port = cfg$port, dbname = redirect$admin_db %||% "postgres",
                          user = cfg$user, password = cfg$password)
  on.exit(DBI::dbDisconnect(admin), add = TRUE)
  exists <- nrow(DBI::dbGetQuery(admin, "SELECT 1 FROM pg_database WHERE datname = $1", params = list(db))) > 0
  if (!exists) DBI::dbExecute(admin, sprintf("CREATE DATABASE %s TEMPLATE %s", db, DBI::dbQuoteIdentifier(admin, redirect$template)))
  cfg$dbname <- db
  limit_path_pools()
  brass_pool(cfg, name = name)
  .brass$pools[[name]]
}

digest_text <- function(x) {
  f <- tempfile(); on.exit(unlink(f))
  writeLines(x, f)
  unname(tools::md5sum(f))
}

#' Drop the PostgreSQL databases made for redirected SQLite paths
#'
#' @param config A PostgreSQL [brass_config()] with rights to drop databases.
#' @return The names of the databases dropped, invisibly.
#' @export
#' @examplesIf interactive() && nzchar(Sys.getenv("BRASSDB_PG_HOST"))
#' # drops the databases that redirected SQLite files were copied to
#' brass_drop_redirected(brass_config("postgres"))
brass_drop_redirected <- function(config) {
  for (n in grep("^pgfile:", names(.brass$pools), value = TRUE)) brass_close(n)
  admin <- DBI::dbConnect(RPostgres::Postgres(), host = config$host, port = config$port, dbname = "postgres",
                          user = config$user, password = config$password)
  on.exit(DBI::dbDisconnect(admin), add = TRUE)
  dbs <- DBI::dbGetQuery(admin, "SELECT datname FROM pg_database WHERE datname LIKE 'brass_t_%'")$datname
  for (d in dbs) DBI::dbExecute(admin, sprintf("DROP DATABASE IF EXISTS %s WITH (FORCE)", d))
  invisible(dbs)
}

#' Engine behind a pool name or SQLite path
#'
#' @param x A pool name, or a path as given to [brass_connect()].
#' @return `"sqlite"` or `"postgres"`.
#' @export
#' @examples
#' db <- tempfile(fileext = ".db")
#' con <- brass_connect(db)
#' brass_engine(db)
#' brass_release(con)
#' brass_close_path(db)
brass_engine <- function(x = "default") legacy_ctx(x)$engine
