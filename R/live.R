#' Live data: refresh screens when the data changes, in every R process
#'
#' A queue screen, a ward board or a cashier dashboard usually polls the
#' database every few seconds. With `brass_live()` it refreshes the moment
#' another user commits a change, in whichever R process that user is served
#' by, and does no work in between.
#'
#' * `brass_watch_table()` (in a migration, as the table owner) makes a table
#'   announce its changes: on PostgreSQL a statement trigger sends
#'   `NOTIFY brass_t_<table>` at commit; on SQLite row triggers bump a
#'   version in `brass_changes`.
#' * `brass_notify()` announces a change by hand, for example after a batch
#'   of updates (inside a transaction it is sent at commit).
#' * `brass_live()` returns a Shiny reactive that changes value each time one
#'   of its channels is announced. Use it inside `reactive()` or `render*()`
#'   to re-run them; `brass_live_query()` wraps the usual case.
#' * `brass_on_change()` is the same without Shiny: it calls a function.
#'
#' Each R process keeps one listening connection to PostgreSQL, outside the
#' pools, and checks it on the main `later` loop (every `interval` seconds,
#' 0.1 by default), which Shiny runs. On SQLite it reads `brass_changes`
#' every `interval` seconds instead. Notifications carry no data: screens
#' re-run their own queries, so clinic scoping and permissions still apply.
#'
#' @param table Table to watch.
#' @param pool Pool name.
#' @return `brass_watch_table()`: the channel name, invisibly.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_execute("CREATE TABLE queue (id INTEGER PRIMARY KEY, name TEXT)")
#' brass_watch_table("queue")
#' seen <- 0
#' stop_it <- brass_on_change("brass_t_queue", function(ch) seen <<- seen + 1, interval = 0.05)
#' brass_execute("INSERT INTO queue (name) VALUES ('A')")
#' for (i in 1:10) later::run_now(0.05)
#' seen
#' stop_it()
#' brass_close()
brass_watch_table <- function(table, pool = "default") {
  if (!grepl("^[A-Za-z_][A-Za-z0-9_]*$", table)) brass_abort("`table` must be a plain table name.", class = "brassdb_sql")
  ctx <- get_ctx(pool)
  ch <- channel_of(table)
  if (ctx$engine == "postgres") {
    brass_execute(paste(
      "CREATE OR REPLACE FUNCTION brass_notify_change() RETURNS trigger LANGUAGE plpgsql AS",
      "$f$ BEGIN PERFORM pg_notify('brass_t_' || lower(TG_TABLE_NAME), TG_OP); RETURN NULL; END $f$"), pool = pool)
    brass_execute(sprintf("DROP TRIGGER IF EXISTS brass_watch ON \"%s\"", table), pool = pool)
    brass_execute(sprintf("CREATE TRIGGER brass_watch AFTER INSERT OR UPDATE OR DELETE OR TRUNCATE ON \"%s\" FOR EACH STATEMENT EXECUTE FUNCTION brass_notify_change()", table), pool = pool)
  } else {
    changes_setup(ctx)
    for (op in c("INSERT", "UPDATE", "DELETE")) {
      brass_execute(sprintf("DROP TRIGGER IF EXISTS \"brass_watch_%s_%s\"", table, tolower(op)), pool = pool)
      brass_execute(sprintf(paste(
        "CREATE TRIGGER \"brass_watch_%s_%s\" AFTER %s ON \"%s\" BEGIN",
        "INSERT INTO brass_changes (channel, version, changed_at) VALUES ('%s', 1, CURRENT_TIMESTAMP)",
        "ON CONFLICT (channel) DO UPDATE SET version = version + 1, changed_at = CURRENT_TIMESTAMP; END"),
        table, tolower(op), op, table, ch), pool = pool)
    }
  }
  invisible(ch)
}

#' @rdname brass_watch_table
#' @param channel Channel name: a table's is `brass_t_<table>` (lower case);
#'   any other name of letters, digits and `_` works for [brass_notify()].
#' @return `brass_notify()`: `TRUE`, invisibly.
#' @export
brass_notify <- function(channel, pool = "default") {
  check_channel(channel)
  ctx <- get_ctx(pool)
  if (ctx$engine == "postgres") {
    run_statement(ctx, "SELECT pg_notify(?, '')", list(channel), DBI::dbGetQuery, "notify")
  } else {
    changes_setup(ctx)
    run_statement(ctx, paste("INSERT INTO brass_changes (channel, version, changed_at) VALUES (?, 1, CURRENT_TIMESTAMP)",
                             "ON CONFLICT (channel) DO UPDATE SET version = version + 1, changed_at = CURRENT_TIMESTAMP"),
                  list(channel), DBI::dbExecute, "notify")
  }
  invisible(TRUE)
}

#' @rdname brass_watch_table
#' @param channels Channel names or watched table names (a table name is
#'   turned into its channel).
#' @param callback A function called with the channel name on each change.
#' @param interval Seconds between checks.
#' @return `brass_on_change()`: a function with no arguments that stops listening.
#' @export
brass_on_change <- function(channels, callback, interval = 0.1, pool = "default") {
  if (!is.function(callback)) brass_abort("`callback` must be a function.", class = "brassdb_config")
  channels <- vapply(channels, function(x) if (grepl("^brass_t_", x) || !table_like(x, pool)) x else channel_of(x), "")
  for (ch in channels) check_channel(ch)
  hub <- live_hub(pool, interval)
  id <- paste0("sub", hub$next_id <- hub$next_id + 1L)
  hub$subs[[id]] <- list(channels = unname(channels), fn = callback)
  live_ensure_listening(hub)
  invisible(function() { hub$subs[[id]] <- NULL; invisible(TRUE) })
}

#' @rdname brass_watch_table
#' @param session The Shiny session; the subscription ends with it.
#' @return `brass_live()`: a Shiny reactive returning a change counter.
#' @export
brass_live <- function(channels, interval = 0.1, pool = "default", session = shiny::getDefaultReactiveDomain()) {
  if (!requireNamespace("shiny", quietly = TRUE)) brass_abort("brass_live() needs the shiny package.", class = "brassdb_config")
  counter <- shiny::reactiveVal(0L)
  stop_it <- brass_on_change(channels, function(ch) counter(shiny::isolate(counter()) + 1L), interval = interval, pool = pool)
  if (!is.null(session)) session$onSessionEnded(stop_it)
  shiny::reactive(counter())
}

#' @rdname brass_watch_table
#' @param sql,params A query and its parameters, as for [brass_query()].
#' @param tables Watched tables (or channels) whose changes re-run the query.
#' @param debounce_ms Wait this long after a change before re-running, so a
#'   burst of commits costs one query.
#' @return `brass_live_query()`: a Shiny reactive returning the query's data frame.
#' @export
brass_live_query <- function(sql, params = NULL, tables, debounce_ms = 200, pool = "default",
                             session = shiny::getDefaultReactiveDomain()) {
  changed <- brass_live(tables, pool = pool, session = session)
  if (debounce_ms > 0) changed <- shiny::debounce(changed, debounce_ms)
  shiny::reactive({
    changed()
    p <- if (is.function(params)) params() else params
    brass_query(sql, p, pool = pool)
  })
}

# ---- internals ----

channel_of <- function(table) paste0("brass_t_", tolower(table))

check_channel <- function(ch) {
  if (!is.character(ch) || length(ch) != 1 || !grepl("^[A-Za-z_][A-Za-z0-9_]{0,62}$", ch))
    brass_abort("A channel name must be letters, digits and '_' (at most 63).", class = "brassdb_config")
  invisible(ch)
}

# a name that is a table in the pool's database (so it is turned into brass_t_<table>)
table_like <- function(x, pool) {
  tryCatch(brass_with_connection(function(con) DBI::dbExistsTable(con, x), pool = pool), error = function(e) FALSE)
}

changes_setup <- function(ctx) {
  if (isTRUE(ctx$changes_ready)) return(invisible())
  run_statement(ctx, "CREATE TABLE IF NOT EXISTS brass_changes (channel TEXT PRIMARY KEY, version INTEGER NOT NULL, changed_at TEXT)",
                NULL, DBI::dbExecute, "changes_setup")
  ctx$changes_ready <- TRUE
  invisible()
}

# One hub per pool: the subscriptions, the listening connection (PostgreSQL)
# or the last versions seen (SQLite), and the later() tick that checks them.
live_hub <- function(pool, interval) {
  ctx <- get_ctx(pool)
  if (is.null(.brass$live)) .brass$live <- list()
  hub <- .brass$live[[ctx$name]]
  if (is.null(hub)) {
    hub <- new.env(parent = emptyenv())
    hub$pool <- ctx$name
    hub$subs <- list()
    hub$next_id <- 0L
    hub$listening <- character()
    hub$con <- NULL
    hub$versions <- list()
    hub$ticking <- FALSE
    hub$delivered <- 0
    .brass$live[[ctx$name]] <- hub
  }
  hub$interval <- min(interval, hub$interval %||% interval)
  hub
}

live_channels <- function(hub) unique(unlist(lapply(hub$subs, `[[`, "channels")))

live_ensure_listening <- function(hub) {
  ctx <- get_ctx(hub$pool)
  if (ctx$engine == "postgres") {
    if (is.null(hub$con) || !isTRUE(tryCatch(DBI::dbIsValid(hub$con), error = function(e) FALSE))) {
      hub$con <- listen_connection(ctx$config, character())
      hub$listening <- character()
    }
    for (ch in setdiff(live_channels(hub), hub$listening)) {
      DBI::dbExecute(hub$con, paste("LISTEN", DBI::dbQuoteIdentifier(hub$con, ch)))
      hub$listening <- c(hub$listening, ch)
    }
  } else {
    changes_setup(ctx)
    for (ch in setdiff(live_channels(hub), names(hub$versions))) hub$versions[[ch]] <- live_sqlite_version(hub, ch)
  }
  if (!hub$ticking) { hub$ticking <- TRUE; live_later(hub, function() live_tick(hub)) }
  invisible()
}

live_sqlite_version <- function(hub, ch) {
  v <- brass_query("SELECT version FROM brass_changes WHERE channel = ?", list(ch), pool = hub$pool)$version
  if (length(v)) as.numeric(v) else 0
}

live_deliver <- function(hub, ch) {
  for (s in hub$subs) if (ch %in% s$channels) try(s$fn(ch), silent = TRUE)
  hub$delivered <- hub$delivered + 1
}

live_tick <- function(hub) {
  if (!length(hub$subs) || is.null(.brass$pools[[hub$pool]])) {
    # nobody listens any more, or the pool closed: stop and release the connection
    hub$ticking <- FALSE
    if (!is.null(hub$con)) try(DBI::dbDisconnect(hub$con), silent = TRUE)
    hub$con <- NULL
    hub$listening <- character()
    hub$versions <- list()
    return(invisible())
  }
  ctx <- get_ctx(hub$pool)
  if (ctx$engine == "postgres") {
    got <- character()
    ok <- tryCatch({
      repeat {
        n <- RPostgres::postgresWaitForNotify(hub$con, 0)
        if (is.null(n)) break
        got <- c(got, n$channel)
      }
      TRUE
    }, error = function(e) FALSE)
    if (!ok) {
      # connection lost: reconnect, and tell everyone once, since changes may have been missed
      try(DBI::dbDisconnect(hub$con), silent = TRUE)
      hub$con <- NULL
      try(live_ensure_listening(hub), silent = TRUE)
      got <- live_channels(hub)
    }
    for (ch in unique(got)) live_deliver(hub, ch)
  } else {
    for (ch in live_channels(hub)) {
      v <- tryCatch(live_sqlite_version(hub, ch), error = function(e) NA)
      if (is.na(v)) next
      if (!identical(v, hub$versions[[ch]])) { hub$versions[[ch]] <- v; live_deliver(hub, ch) }
    }
  }
  live_later(hub, function() live_tick(hub))
  invisible()
}

# The tick runs on a child of the main later loop: Shiny runs it with the main
# loop, but code that waits for the main loop to empty (shiny::testServer(),
# promises) does not wait for it forever.
live_later <- function(hub, f) {
  if (is.null(hub$loop) || !later::exists_loop(hub$loop)) hub$loop <- later::create_loop(parent = later::global_loop())
  later::later(f, hub$interval, loop = hub$loop)
}
