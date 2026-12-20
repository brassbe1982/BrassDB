#' Separate connection budgets for interactive, report and job work
#'
#' A heavy report should never take the connection a payment is waiting for.
#' `brass_workload_pools()` opens one pool per workload from the same
#' configuration: the interactive pool under `name`, and the others under
#' `"<name>@<workload>"` (for example `"default@report"`), each with its own
#' `pool_max` and statement timeout. Code inside `brass_with_workload()` then
#' runs on that workload's pool without changing a single `brass_*()` call:
#' `pool = "default"` resolves to `"default@report"`.
#'
#' A transaction already open on the interactive pool keeps its connection:
#' the routing applies to work that starts inside `brass_with_workload()`.
#'
#' @param config A [brass_config()] object; its `pool_max` is ignored in favour
#'   of `budgets`.
#' @param budgets Named integer vector: connections per workload in this R
#'   process. Must include `interactive`. See [brass_pool_budget()].
#' @param timeouts_ms Named vector of statement timeouts per workload
#'   (PostgreSQL). Workloads not named keep the config's timeout.
#' @param name Base pool name.
#' @param replace Passed to [brass_pool()].
#' @return The pool names, invisibly.
#' @export
#' @examples
#' cfg <- brass_config("sqlite", path = tempfile(fileext = ".db"))
#' brass_workload_pools(cfg, budgets = c(interactive = 4, report = 2))
#' brass_with_workload("report", function() brass_query("SELECT 1 AS one"))
#' brass_close(NULL)
brass_workload_pools <- function(config, budgets = c(interactive = 8L, report = 3L, job = 2L),
                                 timeouts_ms = c(report = 120000L, job = 600000L),
                                 name = "default", replace = FALSE) {
  if (is.null(names(budgets)) || !"interactive" %in% names(budgets))
    brass_abort("`budgets` must be a named vector that includes `interactive`.", class = "brassdb_config")
  bad <- setdiff(names(budgets), "interactive")
  bad <- bad[!grepl("^[a-z][a-z0-9_]*$", bad)]
  if (length(bad)) brass_abort("Workload names must be lower-case words.", class = "brassdb_config")
  opened <- character()
  for (w in names(budgets)) {
    cfg <- config
    cfg$pool_max <- as.integer(budgets[[w]])
    cfg$pool_min <- min(cfg$pool_min, cfg$pool_max)
    if (w %in% names(timeouts_ms)) cfg$statement_timeout_ms <- as.integer(timeouts_ms[[w]])
    if (w != "interactive") cfg$application_name <- paste0(config$application_name, "/", w)
    validate_config(cfg)
    pool_name <- if (w == "interactive") name else paste0(name, "@", w)
    brass_pool(cfg, name = pool_name, replace = replace)
    opened <- c(opened, pool_name)
  }
  invisible(opened)
}

#' @rdname brass_workload_pools
#' @param workload The workload to run `code` under, such as `"report"`.
#' @param code A function with no arguments.
#' @return `brass_with_workload()`: the value of `code`.
#' @export
brass_with_workload <- function(workload, code) {
  if (!is.character(workload) || length(workload) != 1) brass_abort("`workload` must be a single string.", class = "brassdb_config")
  if (!is.function(code)) brass_abort("`code` must be a function.", class = "brassdb_config")
  old <- .brass$workload
  .brass$workload <- if (identical(workload, "interactive")) NULL else workload
  on.exit(.brass$workload <- old, add = TRUE)
  code()
}

#' Size the connection pools of a multi-process deployment
#'
#' Every R process has its own pools, so the connections a server needs are
#' the per-process budgets times the number of processes, plus the job
#' workers, plus what administrators and backups need. This turns the
#' server's `max_connections` into per-process budgets that cannot exceed it.
#'
#' @param app_processes Number of R processes serving the app.
#' @param max_connections PostgreSQL `max_connections`.
#' @param reserved Connections kept free for administrators, backups,
#'   migrations and monitoring.
#' @param job_workers Number of background job worker processes; each gets
#'   `job_worker_pool` connections.
#' @param job_worker_pool Connections per job worker.
#' @param shares Share of each app process's budget per workload.
#' @param max_per_process Upper bound per process: more connections than CPU
#'   cores rarely helps, as one R process runs one query at a time per
#'   session callback.
#' @return A list with `per_process` (named integer budgets for
#'   [brass_workload_pools()]), `total` (connections used at full load),
#'   `max_connections`, `headroom`, and a one-line `summary`.
#' @export
#' @examples
#' brass_pool_budget(app_processes = 6, max_connections = 100)
brass_pool_budget <- function(app_processes, max_connections = 100L, reserved = 10L,
                              job_workers = 1L, job_worker_pool = 2L,
                              shares = c(interactive = 0.6, report = 0.25, job = 0.15),
                              max_per_process = 12L) {
  app_processes <- as.integer(app_processes)
  if (is.na(app_processes) || app_processes < 1) brass_abort("`app_processes` must be at least 1.", class = "brassdb_config")
  if (!"interactive" %in% names(shares)) brass_abort("`shares` must include `interactive`.", class = "brassdb_config")
  available <- as.integer(max_connections) - as.integer(reserved) - as.integer(job_workers) * as.integer(job_worker_pool)
  if (available < length(shares) * app_processes)
    brass_abort(sprintf("max_connections = %d leaves %d connections for %d app processes: raise max_connections or run fewer processes.",
                        max_connections, max(available, 0), app_processes), class = "brassdb_config")
  per_proc_total <- min(floor(available / app_processes), max_per_process)
  shares <- shares / sum(shares)
  b <- floor(per_proc_total * shares)
  b[b < 1] <- 1
  # give rounding leftovers to the interactive pool
  b[["interactive"]] <- b[["interactive"]] + max(0L, per_proc_total - sum(b))
  b <- vapply(b, as.integer, integer(1))
  total <- sum(b) * app_processes + job_workers * job_worker_pool
  list(per_process = b, total = as.integer(total), max_connections = as.integer(max_connections),
       headroom = as.integer(max_connections - total),
       summary = sprintf("%d app processes x (%s) + %d job workers x %d = %d of %d connections; %d left for admin and backups.%s",
                         app_processes, paste(names(b), b, sep = " ", collapse = ", "), job_workers, job_worker_pool,
                         total, max_connections, max_connections - total,
                         if (per_proc_total == max_per_process && floor(available / app_processes) > max_per_process)
                           sprintf(" Each process is capped at %d on purpose: an R process runs one query at a time, so a larger pool would stay idle. For more capacity add app processes.", max_per_process)
                         else ""))
}
