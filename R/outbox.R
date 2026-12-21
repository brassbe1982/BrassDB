#' Transactional outbox
#'
#' An event written with `brass_emit()` commits or rolls back together with
#' the business change around it, so a committed payment can never lose its
#' "payment posted" event, and a rolled-back one never sends it. A separate
#' process runs `brass_outbox_dispatch()` (or `brass_outbox_worker()`), which
#' hands each committed event to the handler for its topic: refresh the
#' analytics extracts, send an SMS, call another system.
#'
#' Delivery is at least once: a handler that fails is retried with growing
#' delays, and after `max_attempts` the event is `dead` and shows in
#' [brass_outbox_status()] for someone to look at. A dispatcher that died
#' mid-event leaves it `processing`; it is picked up again after
#' `stale_minutes`. Handlers must therefore be idempotent: the event `id` is
#' unique and can be recorded to skip a repeat.
#'
#' Events live in table `brass_outbox` ([brass_outbox_setup()]). On
#' PostgreSQL each event also sends `NOTIFY brass_outbox` at commit, so a
#' waiting worker starts at once instead of at its next poll; several
#' dispatchers can run side by side (`FOR UPDATE SKIP LOCKED`).
#'
#' @param topic Event topic, for example `"payment.posted"`.
#' @param payload A list, stored as JSON.
#' @param key Optional business key (an invoice number), for idempotent handlers and searches.
#' @param pool Pool name.
#' @return `brass_emit()`: the event id.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_outbox_setup()
#' brass_transaction(function() brass_emit("payment.posted", list(amount = 1000)))
#' brass_outbox_dispatch(list(payment.posted = function(payload, event) TRUE))
#' brass_outbox_status()
#' brass_close()
brass_emit <- function(topic, payload = list(), key = NULL, pool = "default") {
  if (!is.character(topic) || length(topic) != 1 || !grepl("^[A-Za-z0-9_.:-]+$", topic))
    brass_abort("`topic` must be one name of letters, digits, '.', ':', '_' or '-'.", class = "brassdb_config")
  ctx <- get_ctx(pool)
  if (is.null(ctx$tx_con))
    brass_abort("brass_emit() must run inside brass_transaction(), so the event commits with the change it reports.",
                class = "brassdb_config")
  now <- utc_now()
  id <- brass_insert("brass_outbox", list(
    topic = topic, event_key = if (is.null(key)) NA_character_ else as.character(key),
    payload = as.character(jsonlite::toJSON(payload, auto_unbox = TRUE, null = "null", digits = NA)),
    status = "pending", attempts = 0L, available_at = now, created_at = now,
    clinic_id = brass_clinic_id(pool), created_by = brass_actor()$username %||% NA_character_), pool = pool)
  if (ctx$engine == "postgres") run_statement(ctx, "SELECT pg_notify('brass_outbox', ?)", list(topic), DBI::dbGetQuery, "emit")
  id
}

#' @rdname brass_emit
#' @param handlers Named list of functions `function(payload, event)`, one per topic.
#' @param batch Most events handled in one call.
#' @param max_attempts Attempts before an event is `dead`.
#' @param backoff_s Delay before the first retry; each later retry doubles it (at most one hour).
#' @param stale_minutes An event `processing` for longer is claimed again.
#' @return `brass_outbox_dispatch()`: a one-row data frame with `done`,
#'   `retried` and `dead` counts.
#' @export
brass_outbox_dispatch <- function(handlers, batch = 100L, max_attempts = 8L, backoff_s = 5,
                                  stale_minutes = 10, pool = "default") {
  if (!is.list(handlers) || is.null(names(handlers))) brass_abort("`handlers` must be a named list of functions.", class = "brassdb_config")
  ctx <- get_ctx(pool)
  worker <- process_id()
  counts <- c(done = 0L, retried = 0L, dead = 0L)
  after <- 0
  for (i in seq_len(batch)) {
    # ids only go up within one call, so an event that just failed waits for the next call
    ev <- outbox_claim(ctx, names(handlers), worker, stale_minutes, pool, after)
    if (is.null(ev)) break
    after <- ev$id
    payload <- if (is.na(ev$payload)) list() else jsonlite::fromJSON(ev$payload, simplifyVector = TRUE)
    actor <- if (is.na(ev$created_by)) "brass_outbox" else ev$created_by
    run <- function() handlers[[ev$topic]](payload, ev)
    res <- tryCatch(brass_with_actor(actor, function() {
      if (!is.na(ev$clinic_id) && ctx$engine == "postgres") brass_with_clinic(ev$clinic_id, run, pool = pool) else run()
    }), error = function(e) structure(list(message = conditionMessage(e)), class = "brass_outbox_error"))
    if (inherits(res, "brass_outbox_error")) {
      dead <- ev$attempts >= max_attempts
      delay <- min(3600, backoff_s * 2^(ev$attempts - 1))
      all_clinics(pool, function() brass_execute(
        "UPDATE brass_outbox SET status = ?, error = ?, available_at = ?, processed_at = ?, worker = NULL WHERE id = ?",
        list(if (dead) "dead" else "pending", substr(res$message, 1, 2000), utc_text(Sys.time() + delay),
             if (dead) utc_now() else NA_character_, ev$id), pool = pool))
      counts[[if (dead) "dead" else "retried"]] <- counts[[if (dead) "dead" else "retried"]] + 1L
    } else {
      all_clinics(pool, function() brass_execute(
        "UPDATE brass_outbox SET status = 'done', error = NULL, processed_at = ? WHERE id = ?",
        list(utc_now(), ev$id), pool = pool))
      counts[["done"]] <- counts[["done"]] + 1L
    }
  }
  as.data.frame(as.list(counts))
}

#' @rdname brass_emit
#' @param poll Seconds between checks when no notification arrives.
#' @param max_seconds Stop after this many seconds (`Inf`: run until the process is stopped).
#' @param ... Passed to [brass_outbox_dispatch()] (`batch`, `max_attempts`, `backoff_s`, `stale_minutes`).
#' @return `brass_outbox_worker()`: total events handled, invisibly.
#' @export
brass_outbox_worker <- function(handlers, poll = 5, max_seconds = Inf, pool = "default", ...) {
  ctx <- get_ctx(pool)
  listener <- if (ctx$engine == "postgres") listen_connection(ctx$config, "brass_outbox") else NULL
  on.exit(if (!is.null(listener)) try(DBI::dbDisconnect(listener), silent = TRUE), add = TRUE)
  t_end <- Sys.time() + max_seconds
  total <- 0L
  repeat {
    r <- brass_outbox_dispatch(handlers, pool = pool, ...)
    total <- total + sum(unlist(r))
    if (Sys.time() >= t_end) break
    if (r$done + r$retried + r$dead > 0) next
    wait <- min(poll, max(0, as.numeric(difftime(t_end, Sys.time(), units = "secs"))))
    if (!is.null(listener)) {
      n <- tryCatch(RPostgres::postgresWaitForNotify(listener, as.integer(max(1, ceiling(wait)))), error = function(e) {
        try(DBI::dbDisconnect(listener), silent = TRUE)
        listener <<- tryCatch(listen_connection(ctx$config, "brass_outbox"), error = function(e) NULL)
        NULL
      })
      while (!is.null(n) && !is.null(listener)) n <- RPostgres::postgresWaitForNotify(listener, 0)
    } else Sys.sleep(wait)
  }
  invisible(total)
}

#' @rdname brass_emit
#' @return `brass_outbox_status()`: one row per topic and status with `n`,
#'   and `oldest_pending_s`, the age of the oldest pending event (the lag).
#' @export
brass_outbox_status <- function(pool = "default") {
  # an operator's view: events of every clinic
  r <- all_clinics(pool, function() brass_query(
    "SELECT topic, status, COUNT(*) AS n, MIN(created_at) AS oldest FROM brass_outbox GROUP BY topic, status ORDER BY topic, status",
    pool = pool))
  if (!nrow(r)) return(data.frame(topic = character(), status = character(), n = numeric(), oldest_pending_s = numeric()))
  old <- as.POSIXct(r$oldest, tz = "UTC", format = "%Y-%m-%d %H:%M:%S")
  r$oldest_pending_s <- ifelse(r$status == "pending", round(as.numeric(difftime(Sys.time(), old, units = "secs"))), NA_real_)
  r$n <- as.numeric(r$n)
  r$oldest <- NULL
  r
}

#' @rdname brass_emit
#' @param ids Event ids of `dead` events to try again.
#' @return `brass_outbox_retry()`: events put back.
#' @export
brass_outbox_retry <- function(ids, pool = "default") {
  n <- 0
  all_clinics(pool, function() {
    for (id in ids) n <<- n + brass_execute(
      "UPDATE brass_outbox SET status = 'pending', attempts = 0, available_at = ?, error = NULL WHERE id = ? AND status = 'dead'",
      list(utc_now(), as.numeric(id)), pool = pool)
  })
  n
}

#' @rdname brass_emit
#' @param keep_days Done events older than this are deleted.
#' @return `brass_outbox_prune()`: events deleted.
#' @export
brass_outbox_prune <- function(keep_days = 30, pool = "default") {
  all_clinics(pool, function() brass_execute(
    "DELETE FROM brass_outbox WHERE status = 'done' AND processed_at < ?",
    list(utc_text(Sys.time() - keep_days * 86400)), pool = pool))
}

#' Create the outbox table
#'
#' Run it in a migration as the owner, like [brass_job_setup()].
#'
#' @param pool Pool name.
#' @return `TRUE`, invisibly.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_outbox_setup()
#' brass_transaction(function() brass_emit("note.created", list(id = 1)))
#' brass_query("SELECT topic FROM brass_outbox")
#' brass_close()
brass_outbox_setup <- function(pool = "default") {
  ctx <- get_ctx(pool)
  id <- if (ctx$engine == "sqlite") "id INTEGER PRIMARY KEY AUTOINCREMENT" else "id bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY"
  brass_execute(paste0("CREATE TABLE IF NOT EXISTS brass_outbox (", id, ",
      topic TEXT NOT NULL, event_key TEXT, payload TEXT, status TEXT NOT NULL DEFAULT 'pending',
      attempts INTEGER NOT NULL DEFAULT 0, available_at TEXT NOT NULL, created_at TEXT NOT NULL, created_by TEXT,
      claimed_at TEXT, processed_at TEXT, worker TEXT, error TEXT, clinic_id INTEGER)"), pool = pool)
  brass_execute("CREATE INDEX IF NOT EXISTS idx_brass_outbox_queue ON brass_outbox (status, available_at)", pool = pool)
  invisible(TRUE)
}

# ---- internals ----

outbox_claim <- function(ctx, topics, worker, stale_minutes, pool, after = 0) {
  now <- utc_now()
  stale <- utc_text(Sys.time() - stale_minutes * 60)
  in_topics <- paste(rep("?", length(topics)), collapse = ", ")
  where <- sprintf("((status = 'pending' AND available_at <= ?) OR (status = 'processing' AND claimed_at < ?)) AND id > ? AND topic IN (%s)", in_topics)
  args <- c(list(now, worker, now, stale, as.numeric(after)), as.list(topics))
  if (ctx$engine == "postgres") {
    r <- all_clinics(pool, function() brass_query(sprintf(
      "UPDATE brass_outbox SET status = 'processing', attempts = attempts + 1, claimed_at = ?, worker = ?
       WHERE id = (SELECT id FROM brass_outbox WHERE %s ORDER BY id LIMIT 1 FOR UPDATE SKIP LOCKED)
       RETURNING *", where), args, pool = pool))
  } else {
    r <- brass_transaction(function() {
      e <- brass_query(sprintf("SELECT id FROM brass_outbox WHERE %s ORDER BY id LIMIT 1", where), args[-(1:2)], pool = pool)
      if (!nrow(e)) return(e)
      brass_execute("UPDATE brass_outbox SET status = 'processing', attempts = attempts + 1, claimed_at = ?, worker = ? WHERE id = ?",
                    list(now, worker, e$id), pool = pool)
      brass_query("SELECT * FROM brass_outbox WHERE id = ?", list(e$id), pool = pool)
    }, pool = pool)
  }
  if (!nrow(r)) NULL else as.list(r[1, , drop = FALSE])
}

# A plain (non-pooled, non-compat) connection that LISTENs on `channels`.
listen_connection <- function(cfg, channels) {
  args <- driver_args(cfg)
  args$drv <- RPostgres::Postgres()
  con <- do.call(DBI::dbConnect, args)
  DBI::dbExecute(con, paste0("SET application_name = ", DBI::dbQuoteString(con, paste0(cfg$application_name, "/listen"))))
  for (ch in channels) DBI::dbExecute(con, paste("LISTEN", DBI::dbQuoteIdentifier(con, ch)))
  con
}
