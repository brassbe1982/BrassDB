# One registry per R process. Each entry is a context environment holding the
# pool, its configuration, its metrics and the connection pinned by an open
# transaction (if any).
.brass <- new.env(parent = emptyenv())
.brass$pools <- list()
.brass$legacy <- list()     # brass_connect(): connection key -> pool name
.brass$where <- list()      # brass_connect() callers, when brassdb.track_connections is TRUE
.brass$released <- list()   # keys already returned, so a second release is a no-op

#' Open a bounded connection pool
#'
#' Creates one pool for an R process and registers it under `name`. Every
#' connection the pool opens gets the engine defaults from `config` (WAL,
#' busy timeout and foreign keys on SQLite; statement, lock and
#' idle-in-transaction timeouts on PostgreSQL).
#'
#' Call it once at app start-up (for example at the top of `app.R` or
#' `global.R`), and [brass_close()] in `onStop()`.
#'
#' @param config A [brass_config()] object.
#' @param name Name to register the pool under. Most apps use one pool, `"default"`.
#' @param replace If `TRUE`, close and replace a pool already registered under `name`.
#' @return The pool name, invisibly.
#' @export
#' @examples
#' cfg <- brass_config("sqlite", path = tempfile(fileext = ".db"))
#' brass_pool(cfg)
#' brass_query("SELECT 1 AS one")
#' brass_close()
brass_pool <- function(config, name = "default", replace = FALSE) {
  if (!inherits(config, "brass_config")) brass_abort("`config` must come from brass_config().", class = "brassdb_config")
  if (!is.null(.brass$pools[[name]])) {
    if (!replace) brass_abort(sprintf("A BrassDB pool named '%s' is already open. Use replace = TRUE or brass_close().", name),
                              class = "brassdb_config")
    brass_close(name)
  }
  drv_args <- driver_args(config)
  # pool schedules its idle and validation timers with later(). Keep them on a
  # private loop so they never sit on the global one: code that waits for the
  # global loop to empty (shiny::testServer(), promises) would otherwise wait
  # for the next idle timeout. The private loop runs at every checkout.
  loop <- later::create_loop(parent = NULL)
  p <- tryCatch(
    later::with_loop(loop, do.call(pool::dbPool, c(drv_args, list(
      minSize = config$pool_min, maxSize = config$pool_max,
      idleTimeout = config$idle_timeout, validationInterval = 60,
      onCreate = function(con) apply_engine_defaults(con, config)
    )))),
    error = function(e) brass_abort(sprintf("BrassDB could not open pool '%s' on %s.", name, config$engine),
                                    class = classify_error(e, config$engine), parent = e)
  )
  ctx <- new.env(parent = emptyenv())
  ctx$name <- name
  ctx$engine <- config$engine
  ctx$config <- config
  ctx$pool <- p
  ctx$loop <- loop
  ctx$tx_con <- NULL
  ctx$tx_depth <- 0L
  ctx$metrics <- new_metrics()
  .brass$pools[[name]] <- ctx
  invisible(name)
}

#' Close a pool
#'
#' @param name Pool name, or `NULL` to close every pool.
#' @return `TRUE` invisibly.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_pools()
#' brass_close()
#' brass_pools()
brass_close <- function(name = "default") {
  names_to_close <- if (is.null(name)) names(.brass$pools) else name
  for (n in names_to_close) {
    ctx <- .brass$pools[[n]]
    if (is.null(ctx)) next
    try(later::with_loop(ctx$loop, pool::poolClose(ctx$pool)), silent = TRUE)
    try(later::destroy_loop(ctx$loop), silent = TRUE)
    .brass$pools[[n]] <- NULL
  }
  invisible(TRUE)
}

#' List the open pools
#' @return A character vector of pool names.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_pools()
#' brass_close()
brass_pools <- function() names(.brass$pools)

get_ctx <- function(pool) {
  if (inherits(pool, "environment") && !is.null(pool$pool)) return(pool)
  wl <- .brass$workload
  if (!is.null(wl) && is.character(pool) && length(pool) == 1 && !grepl("@", pool, fixed = TRUE)) {
    # brass_with_workload(): route to the workload's own pool, unless a
    # transaction is already open on the base pool (it keeps its connection)
    routed <- .brass$pools[[paste0(pool, "@", wl)]]
    base <- .brass$pools[[pool]]
    if (!is.null(routed) && (is.null(base) || is.null(base$tx_con))) return(routed)
  }
  ctx <- .brass$pools[[pool]]
  if (is.null(ctx)) brass_abort(sprintf("No BrassDB pool named '%s'. Call brass_pool() first.", pool),
                                class = "brassdb_no_pool")
  ctx
}

driver_args <- function(cfg) {
  if (cfg$engine == "sqlite") {
    return(list(drv = RSQLite::SQLite(), dbname = cfg$path))
  }
  drv <- if (isTRUE(cfg$sqlite_compat)) compat_driver() else RPostgres::Postgres()
  args <- list(drv = drv, host = cfg$host, port = cfg$port, dbname = cfg$dbname)
  if (!is.null(cfg$user)) args$user <- cfg$user
  if (!is.null(cfg$password)) args$password <- cfg$password
  extra <- cfg$extra
  # 64-bit keys come back as plain numbers unless the caller asks otherwise
  if (is.null(extra$bigint)) extra$bigint <- "numeric"
  c(args, extra)
}

# Engine defaults, set once per physical connection when the pool creates it
apply_engine_defaults <- function(con, cfg) {
  if (cfg$engine == "sqlite") {
    DBI::dbExecute(con, sprintf("PRAGMA busy_timeout = %d", cfg$busy_timeout_ms))
    if (!identical(cfg$path, ":memory:")) DBI::dbGetQuery(con, sprintf("PRAGMA journal_mode = %s", cfg$journal_mode))
    DBI::dbExecute(con, sprintf("PRAGMA foreign_keys = %s", if (isTRUE(cfg$foreign_keys)) "ON" else "OFF"))
    DBI::dbExecute(con, sprintf("PRAGMA synchronous = %s", cfg$synchronous))
  } else {
    DBI::dbExecute(con, sprintf("SET statement_timeout = %d", cfg$statement_timeout_ms))
    DBI::dbExecute(con, sprintf("SET lock_timeout = %d", cfg$lock_timeout_ms))
    DBI::dbExecute(con, sprintf("SET idle_in_transaction_session_timeout = %d", cfg$idle_in_transaction_timeout_ms))
    DBI::dbExecute(con, paste0("SET application_name = ", DBI::dbQuoteString(con, cfg$application_name)))
    # NOTICE messages ("relation already exists, skipping") would flood the R console
    DBI::dbExecute(con, "SET client_min_messages = warning")
    path <- DBI::dbQuoteIdentifier(con, cfg$schema)
    if (isTRUE(cfg$sqlite_compat)) {
      DBI::dbExecute(con, paste0("SET search_path = ", path, ", brass_compat"))
      DBI::dbExecute(con, paste0("SET brass.local_tz = ", DBI::dbQuoteString(con, cfg$local_tz)))
    } else if (cfg$schema != "public") {
      DBI::dbExecute(con, paste0("SET search_path = ", path))
    }
    # clinic scoping (row-level security) reads this setting; '' = no clinic
    set_clinic_setting(con, cfg$clinic_id)
  }
  invisible(con)
}

# Check a connection out, waiting up to checkout_timeout. A connection pinned
# by an open transaction is reused, so every statement inside
# brass_transaction() runs on the same connection.
with_connection <- function(ctx, f) {
  if (!is.null(ctx$tx_con)) return(f(ctx$tx_con))
  con <- checkout(ctx)
  on.exit(pool_return(ctx, con), add = TRUE)
  f(con)
}

checkout <- function(ctx) {
  t0 <- Sys.time()
  deadline <- t0 + ctx$config$checkout_timeout
  pool_housekeeping(ctx)
  repeat {
    con <- tryCatch(later::with_loop(ctx$loop, pool::poolCheckout(ctx$pool)), error = function(e) e)
    if (!inherits(con, "error")) break
    exhausted <- grepl("maximum number of objects", conditionMessage(con), ignore.case = TRUE)
    if (!exhausted) rethrow_classified(con, ctx, "checkout")
    if (Sys.time() >= deadline) {
      metrics_error(ctx$name, "brassdb_pool_exhausted")
      brass_abort(sprintf("No connection free in pool '%s' within %.1f s (pool_max = %d).",
                          ctx$name, ctx$config$checkout_timeout, ctx$config$pool_max),
                  class = "brassdb_pool_exhausted", parent = con)
    }
    # Let promises and later() callbacks return their connections
    later::run_now(0.01)
    Sys.sleep(0.01)
  }
  add_exit_sentinel(ctx, con)
  metrics_checkout(ctx$name, as.numeric(difftime(Sys.time(), t0, units = "secs")) * 1000)
  con
}

#' Run code with a pooled connection
#'
#' For the rare call that needs a raw DBI connection, such as
#' `dplyr::tbl()`. The connection goes back to the pool when `f` returns.
#' Inside [brass_transaction()] it is the transaction's connection.
#'
#' @param f A function taking one argument, the connection.
#' @param pool Pool name.
#' @return The value of `f`.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_execute("CREATE TABLE t (id INTEGER)")
#' brass_with_connection(function(con) DBI::dbListTables(con))
#' brass_close()
brass_with_connection <- function(f, pool = "default") {
  with_connection(get_ctx(pool), f)
}

# Return a connection to its pool; the pool's idle timer goes on the private loop.
pool_return <- function(ctx, con) later::with_loop(ctx$loop, pool::poolReturn(con))

# Run the pool's due timers (idle connections closed, validation).
pool_housekeeping <- function(ctx) {
  if (!is.null(ctx$loop) && later::exists_loop(ctx$loop)) try(later::run_now(0, loop = ctx$loop), silent = TRUE)
  invisible()
}

# pool registers an exit-time finalizer on each connection that warns
# "Checked-out object deleted before being returned" for every connection of a
# pool still open when R quits, idle ones included. R runs exit finalizers
# newest first, so a sentinel registered after the connection's own finalizer
# can close the pool before that warning fires.
add_exit_sentinel <- function(ctx, con) {
  md <- attr(con, "pool_metadata", exact = TRUE)
  if (!is.environment(md) || isTRUE(md$brass_sentinel)) return(invisible())
  md$brass_sentinel <- TRUE
  name <- ctx$name
  sentinel <- new.env(parent = emptyenv())
  ctx$sentinels <- c(ctx$sentinels, sentinel)   # kept alive with the pool, so only exit or close triggers it
  reg.finalizer(sentinel, function(e) {
    cur <- .brass$pools[[name]]
    if (identical(cur, ctx)) try(brass_close(name), silent = TRUE)
  }, onexit = TRUE)
  invisible()
}
