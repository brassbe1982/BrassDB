# In-memory metrics per pool. Cheap enough to run on every call: counters, and
# a ring buffer of the last 1,000 query and checkout times for percentiles.

ring_size <- 1000L

new_metrics <- function() {
  m <- new.env(parent = emptyenv())
  m$started <- Sys.time()
  m$checkouts <- 0L
  m$checkout_ms <- numeric(ring_size); m$checkout_i <- 0L
  m$queries <- 0L
  m$query_ms <- numeric(ring_size); m$query_i <- 0L
  m$query_ms_total <- 0
  m$retries <- 0L
  m$commits <- 0L
  m$rollbacks <- 0L
  m$errors <- integer()
  m
}

metrics_of <- function(name) {
  ctx <- .brass$pools[[name]]
  if (is.null(ctx)) NULL else ctx$metrics
}

ring_push <- function(m, field, idx, value) {
  i <- (m[[idx]] %% ring_size) + 1L
  v <- m[[field]]; v[i] <- value; m[[field]] <- v
  m[[idx]] <- m[[idx]] + 1L
}

metrics_checkout <- function(name, ms) {
  m <- metrics_of(name); if (is.null(m)) return(invisible())
  m$checkouts <- m$checkouts + 1L
  ring_push(m, "checkout_ms", "checkout_i", ms)
}

metrics_query <- function(name, ms) {
  m <- metrics_of(name); if (is.null(m)) return(invisible())
  m$queries <- m$queries + 1L
  m$query_ms_total <- m$query_ms_total + ms
  ring_push(m, "query_ms", "query_i", ms)
}

metrics_error <- function(name, cls) {
  m <- metrics_of(name); if (is.null(m)) return(invisible())
  e <- m$errors
  e[cls] <- (if (is.na(e[cls])) 0L else e[cls]) + 1L
  m$errors <- e
}

metrics_retry <- function(name) { m <- metrics_of(name); if (!is.null(m)) m$retries <- m$retries + 1L }
metrics_commit <- function(name) { m <- metrics_of(name); if (!is.null(m)) m$commits <- m$commits + 1L }
metrics_rollback <- function(name) { m <- metrics_of(name); if (!is.null(m)) m$rollbacks <- m$rollbacks + 1L }

recent <- function(m, field, idx) {
  n <- min(m[[idx]], ring_size)
  if (n == 0) numeric() else m[[field]][seq_len(n)]
}

q <- function(x, p) if (length(x)) unname(stats::quantile(x, p, names = FALSE)) else NA_real_

#' Pool metrics
#'
#' Counters since the pool opened (or since [brass_metrics_reset()]), and
#' latency percentiles over the last 1,000 queries and checkouts.
#'
#' @param pool Pool name.
#' @return A one-row data frame.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_query("SELECT 1")
#' str(brass_metrics())
#' brass_metrics_reset()
#' brass_close()
brass_metrics <- function(pool = "default") {
  ctx <- get_ctx(pool)
  m <- ctx$metrics
  qm <- recent(m, "query_ms", "query_i")
  cm <- recent(m, "checkout_ms", "checkout_i")
  info <- tryCatch(pool::dbGetInfo(ctx$pool), error = function(e) list())
  data.frame(
    pool = ctx$name, engine = ctx$engine,
    since = m$started, queries = m$queries,
    query_ms_p50 = q(qm, 0.5), query_ms_p95 = q(qm, 0.95), query_ms_max = if (length(qm)) max(qm) else NA_real_,
    checkouts = m$checkouts, checkout_wait_ms_p95 = q(cm, 0.95),
    commits = m$commits, rollbacks = m$rollbacks, retries = m$retries,
    errors = sum(m$errors),
    error_classes = if (length(m$errors)) paste(names(m$errors), m$errors, sep = "=", collapse = "; ") else "",
    connections_free = info$numberFreeObjects %||% NA_integer_,
    connections_taken = info$numberTakenObjects %||% NA_integer_,
    pool_max = ctx$config$pool_max,
    stringsAsFactors = FALSE
  )
}

#' @rdname brass_metrics
#' @export
brass_metrics_reset <- function(pool = "default") {
  ctx <- get_ctx(pool)
  ctx$metrics <- new_metrics()
  invisible(TRUE)
}

#' Write a metrics snapshot to a table
#'
#' The optional table sink. Appends one row of [brass_metrics()] to `table`,
#' creating it on first use.
#'
#' @param table Table name.
#' @param pool Pool name.
#' @return `TRUE` invisibly.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_query("SELECT 1")
#' brass_metrics_write()
#' brass_query("SELECT COUNT(*) AS n FROM brass_metrics")
#' brass_close()
brass_metrics_write <- function(table = "brass_metrics", pool = "default") {
  snap <- brass_metrics(pool)
  snap$since <- format(snap$since, "%Y-%m-%d %H:%M:%S", tz = "UTC")
  snap$taken_at <- format(Sys.time(), "%Y-%m-%d %H:%M:%S", tz = "UTC")
  brass_with_connection(function(con) DBI::dbWriteTable(con, table, snap, append = TRUE), pool = pool)
  invisible(TRUE)
}

#' Health check
#'
#' Runs `SELECT 1` through the pool and reports the result with the pool's state.
#'
#' @param pool Pool name.
#' @return A list with `ok`, `latency_ms`, `engine`, `error` and the metrics.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_health()
#' brass_close()
brass_health <- function(pool = "default") {
  ctx <- get_ctx(pool)
  t0 <- Sys.time()
  res <- tryCatch(brass_query("SELECT 1 AS ok", pool = pool), error = function(e) e)
  list(
    ok = !inherits(res, "error"),
    latency_ms = as.numeric(difftime(Sys.time(), t0, units = "secs")) * 1000,
    engine = ctx$engine,
    error = if (inherits(res, "error")) conditionMessage(res) else NA_character_,
    metrics = brass_metrics(pool)
  )
}
