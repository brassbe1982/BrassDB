#' Run code in a transaction
#'
#' Checks out one connection, opens a transaction and runs `code` with every
#' `brass_*()` call pinned to that connection. The transaction commits when
#' `code` returns and rolls back when it raises an error.
#'
#' A nested `brass_transaction()` becomes a savepoint: its failure rolls back
#' only its own work, then the error continues to the outer transaction.
#'
#' The outermost transaction is retried as a whole, at most `max_retries`
#' times with backoff, when it fails with `brassdb_busy` (SQLite),
#' `brassdb_deadlock` (PostgreSQL 40P01) or `brassdb_serialization`
#' (PostgreSQL 40001). Other errors are never retried. Because `code` can run
#' more than once, keep side effects outside the database (sending a message,
#' writing a file) after the transaction returns.
#'
#' On SQLite the transaction starts with `BEGIN IMMEDIATE`, which takes the
#' write lock at the start, so two writers cannot deadlock on a lock upgrade.
#'
#' @param code A function with no arguments, or one argument that receives the
#'   connection.
#' @param pool Pool name.
#' @param isolation PostgreSQL isolation level: `"read committed"` (default),
#'   `"repeatable read"` or `"serializable"`. Ignored on SQLite.
#' @param sqlite_mode `"immediate"` (default) or `"deferred"`, for read-only work.
#' @return The value of `code`.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_execute("CREATE TABLE acct (id INTEGER PRIMARY KEY, bal REAL)")
#' brass_transaction(function() {
#'   brass_execute("INSERT INTO acct (bal) VALUES (?)", list(100))
#'   brass_execute("INSERT INTO acct (bal) VALUES (?)", list(-100))
#' })
#' brass_query("SELECT SUM(bal) AS total FROM acct")
#' brass_close()
brass_transaction <- function(code, pool = "default",
                              isolation = c("read committed", "repeatable read", "serializable"),
                              sqlite_mode = c("immediate", "deferred")) {
  if (!is.function(code)) brass_abort("`code` must be a function.", class = "brassdb_config")
  isolation <- match.arg(isolation)
  sqlite_mode <- match.arg(sqlite_mode)
  ctx <- get_ctx(pool)
  if (!is.null(ctx$tx_con)) return(run_savepoint(ctx, code))
  with_retry(ctx, function() run_outer(ctx, code, isolation, sqlite_mode))
}

#' @rdname brass_transaction
#' @return `brass_in_transaction()`: `TRUE` when a transaction is open on the pool.
#' @export
brass_in_transaction <- function(pool = "default") !is.null(get_ctx(pool)$tx_con)

call_code <- function(code, con) if (length(formals(code)) >= 1) code(con) else code()

tx_exec <- function(ctx, con, sql) {
  tryCatch(DBI::dbExecute(con, sql), error = function(e) rethrow_classified(e, ctx, sql))
}

run_outer <- function(ctx, code, isolation, sqlite_mode) {
  con <- checkout(ctx)
  open <- FALSE
  on.exit({
    if (open) try(DBI::dbExecute(con, "ROLLBACK"), silent = TRUE)   # interrupt or unexpected exit
    ctx$tx_con <- NULL
    ctx$tx_depth <- 0L
    pool_return(ctx, con)
  }, add = TRUE)

  begin <- if (ctx$engine == "sqlite") {
    if (sqlite_mode == "immediate") "BEGIN IMMEDIATE" else "BEGIN DEFERRED"
  } else {
    paste("BEGIN ISOLATION LEVEL", toupper(isolation))
  }
  tx_exec(ctx, con, begin)
  open <- TRUE
  compat_immediate_lock(ctx, con, sqlite_mode)
  ctx$tx_con <- con
  ctx$tx_depth <- 1L
  ctx$tx_refs <- 0L

  res <- tryCatch(call_code(code, con), error = function(e) {
    try(DBI::dbExecute(con, "ROLLBACK"), silent = TRUE)
    open <<- FALSE
    metrics_rollback(ctx$name)
    stop(e)
  })
  commit <- tryCatch(DBI::dbExecute(con, "COMMIT"), error = function(e) e)
  if (inherits(commit, "error")) {
    try(DBI::dbExecute(con, "ROLLBACK"), silent = TRUE)
    open <- FALSE
    metrics_rollback(ctx$name)
    rethrow_classified(commit, ctx, "commit")
  }
  open <- FALSE
  metrics_commit(ctx$name)
  res
}

run_savepoint <- function(ctx, code) {
  con <- ctx$tx_con
  depth <- ctx$tx_depth + 1L
  sp <- paste0("brass_sp_", depth)
  tx_exec(ctx, con, paste("SAVEPOINT", sp))
  ctx$tx_depth <- depth
  on.exit(ctx$tx_depth <- depth - 1L, add = TRUE)
  res <- tryCatch(call_code(code, con), error = function(e) {
    try(DBI::dbExecute(con, paste("ROLLBACK TO SAVEPOINT", sp)), silent = TRUE)
    try(DBI::dbExecute(con, paste("RELEASE SAVEPOINT", sp)), silent = TRUE)
    stop(e)
  })
  tx_exec(ctx, con, paste("RELEASE SAVEPOINT", sp))
  res
}
