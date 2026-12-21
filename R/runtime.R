#' Cross-process heartbeats and metrics
#'
#' A multi-process deployment runs several R processes per app, each with its
#' own pools and in-memory [brass_metrics()]. `brass_heartbeat()` writes one
#' row per process to the table `brass_runtime`: who it is, when it was last
#' alive, and a snapshot of every pool's metrics. `brass_runtime_status()`
#' reads them back for the whole server, so one screen (or [brass_doctor()])
#' sees every process.
#'
#' `brass_runtime_start()` schedules the heartbeat every `every` seconds on
#' the main `later` loop, which Shiny runs; call it once at app start-up,
#' after the pools are open. It returns a function that stops it.
#'
#' @param app App name, for example `"caims"`.
#' @param role `"app"` for a Shiny process, `"worker"` for a job worker.
#' @param port The port the process listens on, if any.
#' @param pool Pool the heartbeat is written through.
#' @return `brass_heartbeat()`: `TRUE` invisibly.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_heartbeat("demo")
#' brass_runtime_status()
#' brass_runtime_prune()
#' brass_close()
brass_heartbeat <- function(app, role = "app", port = NA_integer_, pool = "default") {
  ctx <- get_ctx(pool)
  runtime_setup(ctx)
  snaps <- lapply(brass_pools(), function(p) {
    m <- tryCatch(brass_metrics(p), error = function(e) NULL)
    if (is.null(m)) return(NULL)
    m$since <- format(m$since, "%Y-%m-%d %H:%M:%S", tz = "UTC")
    as.list(m)
  })
  snaps <- Filter(Negate(is.null), snaps)
  id <- process_id()
  now <- utc_now()
  started <- .brass$started %||% (.brass$started <- now)
  run_statement(ctx, paste(
    "INSERT INTO brass_runtime (process_id, app, role, host, pid, port, started_at, last_seen, brassdb_version, metrics)",
    "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
    "ON CONFLICT (process_id) DO UPDATE SET app = excluded.app, role = excluded.role, port = excluded.port,",
    "last_seen = excluded.last_seen, brassdb_version = excluded.brassdb_version, metrics = excluded.metrics"),
    list(id, app, role, Sys.info()[["nodename"]], Sys.getpid(), as.integer(port), started, now,
         as.character(utils::packageVersion("BrassDB")),
         as.character(jsonlite::toJSON(snaps, auto_unbox = TRUE, na = "null", digits = NA))),
    DBI::dbExecute, "heartbeat")
  invisible(TRUE)
}

#' @rdname brass_heartbeat
#' @param every Seconds between heartbeats.
#' @return `brass_runtime_start()`: a function with no arguments that stops the heartbeat.
#' @export
brass_runtime_start <- function(app, role = "app", port = NA_integer_, every = 30, pool = "default") {
  state <- new.env(parent = emptyenv())
  state$on <- TRUE
  beat <- function() {
    if (!isTRUE(state$on)) return(invisible())
    try(brass_heartbeat(app, role = role, port = port, pool = pool), silent = TRUE)
    later::later(beat, every)
  }
  beat()
  invisible(function() state$on <- FALSE)
}

#' @rdname brass_heartbeat
#' @param stale_after Seconds without a heartbeat after which a process counts as down.
#' @return `brass_runtime_status()`: one row per process, with `alive`,
#'   `seconds_since`, and the summed `queries`, `errors`, `retries` and the
#'   worst `query_ms_p95` and `checkout_wait_ms_p95` over its pools.
#' @export
brass_runtime_status <- function(app = NULL, stale_after = 90, pool = "default") {
  ctx <- get_ctx(pool)
  runtime_setup(ctx)
  sql <- "SELECT process_id, app, role, host, pid, port, started_at, last_seen, brassdb_version, metrics FROM brass_runtime"
  rows <- if (is.null(app)) run_statement(ctx, paste(sql, "ORDER BY app, role, port"), NULL, DBI::dbGetQuery, "runtime_status")
          else run_statement(ctx, paste(sql, "WHERE app = ? ORDER BY role, port"), list(app), DBI::dbGetQuery, "runtime_status")
  if (!nrow(rows)) return(rows)
  last <- as.POSIXct(rows$last_seen, tz = "UTC", format = "%Y-%m-%d %H:%M:%S")
  rows$seconds_since <- round(as.numeric(difftime(Sys.time(), last, units = "secs")))
  rows$alive <- rows$seconds_since <= stale_after
  agg <- lapply(rows$metrics, function(js) {
    m <- tryCatch(jsonlite::fromJSON(js, simplifyVector = TRUE), error = function(e) NULL)
    num <- function(f, fun) if (is.null(m) || is.null(m[[f]]) || all(is.na(m[[f]]))) NA_real_ else fun(as.numeric(m[[f]]), na.rm = TRUE)
    c(queries = num("queries", sum), errors = num("errors", sum), retries = num("retries", sum),
      query_ms_p95 = num("query_ms_p95", max), checkout_wait_ms_p95 = num("checkout_wait_ms_p95", max),
      connections_taken = num("connections_taken", sum))
  })
  rows <- cbind(rows, as.data.frame(do.call(rbind, agg)))
  rows$metrics <- NULL
  rows
}

#' @rdname brass_heartbeat
#' @param older_than_hours Remove processes not seen for this many hours.
#' @return `brass_runtime_prune()`: rows removed.
#' @export
brass_runtime_prune <- function(older_than_hours = 24, pool = "default") {
  ctx <- get_ctx(pool)
  runtime_setup(ctx)
  cutoff <- format(Sys.time() - older_than_hours * 3600, "%Y-%m-%d %H:%M:%S", tz = "UTC")
  run_statement(ctx, "DELETE FROM brass_runtime WHERE last_seen < ?", list(cutoff), DBI::dbExecute, "runtime_prune")
}

process_id <- function() paste0(Sys.info()[["nodename"]], ":", Sys.getpid())

runtime_setup <- function(ctx) {
  if (isTRUE(ctx$runtime_ready)) return(invisible())
  exists <- with_connection(ctx, function(con) DBI::dbExistsTable(con, "brass_runtime"))
  if (!exists) run_statement(ctx, paste(
    "CREATE TABLE IF NOT EXISTS brass_runtime (process_id TEXT PRIMARY KEY, app TEXT NOT NULL, role TEXT NOT NULL,",
    "host TEXT, pid INTEGER, port INTEGER, started_at TEXT, last_seen TEXT NOT NULL, brassdb_version TEXT, metrics TEXT)"),
    NULL, DBI::dbExecute, "runtime_setup")
  ctx$runtime_ready <- TRUE
  invisible()
}
