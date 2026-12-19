# One registry per R process. Each entry is a context environment holding the
# pool, its configuration, its metrics and the connection pinned by an open
# transaction (if any).
.brass <- new.env(parent = emptyenv())
.brass$pools <- list()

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
  p <- tryCatch(
    do.call(pool::dbPool, c(drv_args, list(
      minSize = config$pool_min, maxSize = config$pool_max,
      idleTimeout = config$idle_timeout, validationInterval = 60,
      onCreate = function(con) apply_engine_defaults(con, config)
    ))),
    error = function(e) brass_abort(sprintf("BrassDB could not open pool '%s' on %s.", name, config$engine),
                                    class = classify_error(e, config$engine), parent = e)
  )
  ctx <- new.env(parent = emptyenv())
  ctx$name <- name
  ctx$engine <- config$engine
  ctx$config <- config
  ctx$pool <- p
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
brass_close <- function(name = "default") {
  names_to_close <- if (is.null(name)) names(.brass$pools) else name
  for (n in names_to_close) {
    ctx <- .brass$pools[[n]]
    if (is.null(ctx)) next
    try(pool::poolClose(ctx$pool), silent = TRUE)
    .brass$pools[[n]] <- NULL
  }
  invisible(TRUE)
}

#' List the open pools
#' @return A character vector of pool names.
#' @export
brass_pools <- function() names(.brass$pools)

get_ctx <- function(pool) {
  if (inherits(pool, "environment") && !is.null(pool$pool)) return(pool)
  ctx <- .brass$pools[[pool]]
  if (is.null(ctx)) brass_abort(sprintf("No BrassDB pool named '%s'. Call brass_pool() first.", pool),
                                class = "brassdb_no_pool")
  ctx
}

driver_args <- function(cfg) {
  if (cfg$engine == "sqlite") {
    return(list(drv = RSQLite::SQLite(), dbname = cfg$path))
  }
  args <- list(drv = RPostgres::Postgres(), host = cfg$host, port = cfg$port, dbname = cfg$dbname)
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
  }
  invisible(con)
}

# Check a connection out, waiting up to checkout_timeout. A connection pinned
# by an open transaction is reused, so every statement inside
# brass_transaction() runs on the same connection.
with_connection <- function(ctx, f) {
  if (!is.null(ctx$tx_con)) return(f(ctx$tx_con))
  con <- checkout(ctx)
  on.exit(pool::poolReturn(con), add = TRUE)
  f(con)
}

checkout <- function(ctx) {
  t0 <- Sys.time()
  deadline <- t0 + ctx$config$checkout_timeout
  repeat {
    con <- tryCatch(pool::poolCheckout(ctx$pool), error = function(e) e)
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
brass_with_connection <- function(f, pool = "default") {
  with_connection(get_ctx(pool), f)
}
