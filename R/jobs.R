#' Background jobs
#'
#' Long work (a yearly report, an export, a bulk import) should not run inside
#' a 'shiny' session, where it blocks every user of that R process. The app
#' queues a job with `brass_job_submit()`; a separate R process runs
#' [brass_job_worker()], picks jobs up one at a time and stores the result.
#' The app polls [brass_job_status()] (for example from `invalidateLater()`)
#' and reads [brass_job_result()].
#'
#' Jobs live in table `brass_jobs` ([brass_job_setup()]). Payloads and results
#' are JSON. On PostgreSQL several workers can run at once: each job is
#' claimed with `FOR UPDATE SKIP LOCKED`, so no job runs twice. On SQLite the
#' claim runs in a `BEGIN IMMEDIATE` transaction.
#'
#' A failed job is retried after `retry_after` seconds until `max_attempts`;
#' then it is `failed` with the error message. A job whose worker died is put
#' back in the queue by [brass_job_recover()], which the worker also runs.
#'
#' @param type Job type, the name of a handler given to [brass_job_worker()].
#' @param payload A list, stored as JSON.
#' @param priority Higher runs first.
#' @param max_attempts Attempts before the job is `failed`.
#' @param run_after Earliest start, a `POSIXct` (now by default).
#' @param pool Pool name.
#' @return `brass_job_submit()`: the job id.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_job_setup()
#' id <- brass_job_submit("sum", list(x = 1:3))
#' brass_job_worker(list(sum = function(p, job) sum(unlist(p$x))), max_jobs = 1, idle_exit = 0)
#' brass_job_status(id)$status
#' brass_job_result(id)
#' brass_close()
brass_job_submit <- function(type, payload = list(), priority = 0L, max_attempts = 3L,
                             run_after = Sys.time(), pool = "default") {
  if (!is.character(type) || length(type) != 1 || !nzchar(type)) brass_abort("`type` must be a name.", class = "brassdb_config")
  brass_insert("brass_jobs", list(
    type = type, payload = as.character(jsonlite::toJSON(payload, auto_unbox = TRUE, null = "null", digits = NA)),
    status = "queued", priority = as.integer(priority), attempts = 0L, max_attempts = as.integer(max_attempts),
    run_after = utc_text(run_after), clinic_id = brass_clinic_id(pool),
    created_at = utc_now(), created_by = brass_actor()$username %||% NA_character_), pool = pool)
}

#' @rdname brass_job_submit
#' @param id Job id.
#' @return `brass_job_status()`: a one-row data frame (`id`, `type`, `status`
#'   (`queued`, `running`, `done`, `failed` or `cancelled`), `attempts`,
#'   `error`, times), zero rows if unknown.
#' @export
brass_job_status <- function(id, pool = "default") {
  brass_query("SELECT id, type, status, attempts, max_attempts, error, created_at, started_at, finished_at, worker
               FROM brass_jobs WHERE id = ?", list(as.numeric(id)), pool = pool)
}

#' @rdname brass_job_submit
#' @return `brass_job_result()`: the handler's value read back from JSON, or
#'   `NULL` while the job is not done.
#' @export
brass_job_result <- function(id, pool = "default") {
  r <- brass_query("SELECT status, result FROM brass_jobs WHERE id = ?", list(as.numeric(id)), pool = pool)
  if (!nrow(r) || r$status != "done" || is.na(r$result)) return(NULL)
  jsonlite::fromJSON(r$result, simplifyVector = TRUE)
}

#' @rdname brass_job_submit
#' @return `brass_job_cancel()`: `TRUE` if a queued job was cancelled.
#' @export
brass_job_cancel <- function(id, pool = "default") {
  brass_execute("UPDATE brass_jobs SET status = 'cancelled', finished_at = ? WHERE id = ? AND status = 'queued'",
                list(utc_now(), as.numeric(id)), pool = pool) > 0
}

#' Run background jobs
#'
#' Runs in its own R process (a script started by the service manager, or
#' `callr::r_bg()` in development). It claims the next due job, calls its
#' handler as `handler(payload, job)`, stores the value as JSON and goes on.
#' The handler runs with [brass_with_actor()] set to the job's creator, and on
#' PostgreSQL under [brass_with_clinic()]'s clinic when the job has one.
#'
#' @param handlers A named list of functions, one per job type.
#' @param poll Seconds between looks at the queue when it is empty.
#' @param max_jobs Stop after this many jobs.
#' @param idle_exit Stop after this many seconds with nothing to do (`Inf`:
#'   never). `0` stops as soon as the queue is empty.
#' @param worker Name recorded on claimed jobs.
#' @param stale_minutes A `running` job not finished after this long is put back
#'   in the queue (its worker is assumed dead).
#' @param retry_after Seconds before a failed attempt is tried again.
#' @param pool Pool name.
#' @return The number of jobs run, invisibly.
#' @export
brass_job_worker <- function(handlers, poll = 1, max_jobs = Inf, idle_exit = Inf,
                             worker = paste0(Sys.info()[["nodename"]], ":", Sys.getpid()),
                             stale_minutes = 30, retry_after = 30, pool = "default") {
  if (!is.list(handlers) || is.null(names(handlers))) brass_abort("`handlers` must be a named list of functions.", class = "brassdb_config")
  done <- 0
  idle_since <- Sys.time()
  last_recover <- -Inf
  while (done < max_jobs) {
    if (as.numeric(Sys.time()) - last_recover > 60) { brass_job_recover(stale_minutes, pool = pool); last_recover <- as.numeric(Sys.time()) }
    job <- job_claim(names(handlers), worker, pool)
    if (is.null(job)) {
      if (as.numeric(difftime(Sys.time(), idle_since, units = "secs")) >= idle_exit) break
      Sys.sleep(poll)
      next
    }
    job_run(job, handlers[[job$type]], retry_after, pool)
    done <- done + 1
    idle_since <- Sys.time()
  }
  invisible(done)
}

#' @rdname brass_job_worker
#' @return `brass_job_recover()`: the number of jobs put back in the queue.
#' @export
brass_job_recover <- function(stale_minutes = 30, pool = "default") {
  cutoff <- utc_text(Sys.time() - stale_minutes * 60)
  all_clinics(pool, function() brass_execute(
    "UPDATE brass_jobs SET status = 'queued', worker = NULL WHERE status = 'running' AND started_at < ?",
    list(cutoff), pool = pool))
}

#' Create the jobs table
#'
#' @param pool Pool name.
#' @return `TRUE`, invisibly.
#' @export
brass_job_setup <- function(pool = "default") {
  ctx <- get_ctx(pool)
  id <- if (ctx$engine == "sqlite") "id INTEGER PRIMARY KEY AUTOINCREMENT" else "id bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY"
  brass_execute(paste0("CREATE TABLE IF NOT EXISTS brass_jobs (", id, ",
      type TEXT NOT NULL, payload TEXT, status TEXT NOT NULL DEFAULT 'queued', priority INTEGER NOT NULL DEFAULT 0,
      attempts INTEGER NOT NULL DEFAULT 0, max_attempts INTEGER NOT NULL DEFAULT 3, run_after TEXT NOT NULL,
      result TEXT, error TEXT, worker TEXT, clinic_id INTEGER, created_at TEXT NOT NULL, created_by TEXT,
      started_at TEXT, finished_at TEXT)"), pool = pool)
  brass_execute("CREATE INDEX IF NOT EXISTS idx_brass_jobs_queue ON brass_jobs (status, run_after, priority)", pool = pool)
  invisible(TRUE)
}

# ---- internals ----

utc_text <- function(t) format(as.POSIXct(t), "%Y-%m-%d %H:%M:%S", tz = "UTC")

job_claim <- function(types, worker, pool) {
  ctx <- get_ctx(pool)
  now <- utc_now()
  in_types <- paste(rep("?", length(types)), collapse = ", ")
  if (ctx$engine == "postgres") {
    # the worker serves every clinic: claim across them, then run in the job's own
    r <- all_clinics(pool, function() brass_query(sprintf(
      "UPDATE brass_jobs SET status = 'running', attempts = attempts + 1, started_at = ?, worker = ?
       WHERE id = (SELECT id FROM brass_jobs WHERE status = 'queued' AND run_after <= ? AND type IN (%s)
                   ORDER BY priority DESC, id LIMIT 1 FOR UPDATE SKIP LOCKED)
       RETURNING *", in_types), c(list(now, worker, now), as.list(types)), pool = pool))
  } else {
    r <- brass_transaction(function() {
      j <- brass_query(sprintf("SELECT id FROM brass_jobs WHERE status = 'queued' AND run_after <= ? AND type IN (%s)
                                ORDER BY priority DESC, id LIMIT 1", in_types), c(list(now), as.list(types)), pool = pool)
      if (!nrow(j)) return(j)
      brass_execute("UPDATE brass_jobs SET status = 'running', attempts = attempts + 1, started_at = ?, worker = ? WHERE id = ?",
                    list(now, worker, j$id), pool = pool)
      brass_query("SELECT * FROM brass_jobs WHERE id = ?", list(j$id), pool = pool)
    }, pool = pool)
  }
  if (!nrow(r)) NULL else as.list(r[1, , drop = FALSE])
}

job_run <- function(job, handler, retry_after, pool) {
  payload <- if (is.na(job$payload)) list() else jsonlite::fromJSON(job$payload, simplifyVector = TRUE)
  actor <- if (is.na(job$created_by)) "brass_job" else job$created_by
  run <- function() handler(payload, job)
  value <- tryCatch(
    brass_with_actor(actor, function() {
      if (!is.na(job$clinic_id) && get_ctx(pool)$engine == "postgres") brass_with_clinic(job$clinic_id, run, pool = pool) else run()
    }),
    error = function(e) structure(list(message = conditionMessage(e)), class = "brass_job_error"))
  if (inherits(value, "brass_job_error")) {
    last <- job$attempts >= job$max_attempts
    all_clinics(pool, function() brass_execute(
      "UPDATE brass_jobs SET status = ?, error = ?, run_after = ?, finished_at = ?, worker = NULL WHERE id = ?",
      list(if (last) "failed" else "queued", substr(value$message, 1, 2000),
           utc_text(Sys.time() + retry_after), if (last) utc_now() else NA_character_, job$id), pool = pool))
    return(invisible(FALSE))
  }
  all_clinics(pool, function() brass_execute(
    "UPDATE brass_jobs SET status = 'done', result = ?, error = NULL, finished_at = ? WHERE id = ?",
    list(as.character(jsonlite::toJSON(value, auto_unbox = TRUE, null = "null", digits = NA)),
         utc_now(), job$id), pool = pool))
  invisible(TRUE)
}
