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
  if (!is.null(ctx$tx_con)) return(ctx$tx_con)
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
  # the connection of an open brass_transaction(): leave it to the transaction
  for (ctx in .brass$pools) if (!is.null(ctx$tx_con) && identical(ctx$tx_con, con)) return(invisible(TRUE))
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
brass_pool_for <- function(path) legacy_ctx(path)$name

#' Close the pool of a SQLite file
#'
#' Call before replacing or deleting the file itself.
#'
#' @param path SQLite file path.
#' @return `TRUE` invisibly.
#' @export
brass_close_path <- function(path) {
  name <- path_pool_name(path)
  for (k in names(.brass$legacy)) if (identical(.brass$legacy[[k]], name)) .brass$legacy[[k]] <- NULL
  brass_close(name)
}

path_pool_name <- function(path) {
  p <- normalizePath(path, winslash = "/", mustWork = FALSE)
  paste0("sqlite:", p)
}

legacy_ctx <- function(x) {
  if (inherits(x, "environment")) return(get_ctx(x))
  if (!is.null(.brass$pools[[x]])) return(.brass$pools[[x]])
  if (!is.character(x) || length(x) != 1 || !nzchar(x))
    brass_abort("brass_connect() needs a pool name or a SQLite file path.", class = "brassdb_config")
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
  names_p <- grep("^sqlite:", names(.brass$pools), value = TRUE)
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
