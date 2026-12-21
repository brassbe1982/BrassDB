#' Analytics on DuckDB, kept away from transactional work
#'
#' Dashboards and management reports scan and aggregate many rows. Run on
#' the transactional PostgreSQL, they compete with payments for CPU and
#' connections. `brass_analytics()` runs them on DuckDB instead, inside the R
#' process, over Parquet extracts of the PostgreSQL tables, so nothing extra
#' runs on the server and nothing needs the internet.
#'
#' * `brass_analytics_setup()` names the extract folder, the tables, and the
#'   DuckDB limits (threads and memory per R process).
#' * `brass_analytics_refresh()` writes the extracts, one Parquet file per
#'   table, replaced atomically so readers never see half a file. Run it from
#'   the job worker or an outbox handler, through a login that sees every
#'   clinic (the report login). A table with a `key` and an `updated` column
#'   is refreshed incrementally: only rows changed since the last refresh are
#'   read from PostgreSQL. Rows deleted from the database are then dropped
#'   from the extract too: the refresh reads the key column alone (a few
#'   megabytes for a million rows) and removes keys that are gone. Give
#'   `deletes = FALSE` for an append-only table to skip that read.
#' * `brass_analytics_check()` compares each extract with its table (row
#'   counts, and for incremental tables the keys) and says what differs.
#'   [brass_doctor()] runs the count part.
#' * `brass_analytics()` runs a query. Tables with an extract are views over
#'   their Parquet files. When a table has a `clinic_id` column and the pool
#'   has a clinic, the view shows that clinic's rows only, as row-level
#'   security does on PostgreSQL; `all_clinics = TRUE` is for consolidated
#'   reports. If DuckDB is not installed, analytics is not set up, or a table
#'   has no extract, the query runs on PostgreSQL through the `report`
#'   workload pool (see [brass_workload_pools()]) when `fallback = TRUE`.
#' * `brass_analytics_freshness()` says how old each extract is, to show
#'   "data as of 10:42" beside a dashboard.
#'
#' Write analytics SQL that both engines accept (standard SQL, `?`
#' placeholders); DuckDB follows PostgreSQL's dialect closely.
#'
#' @param dir Folder of the Parquet extracts, shared by the app processes and
#'   the worker that refreshes them. Defaults to `BRASSDB_ANALYTICS_DIR`,
#'   which packs made by [brass_pack()] set to a shared volume.
#' @param tables Character vector of table names, or a named list whose
#'   elements are `NULL` (full refresh) or `list(key = "id", updated =
#'   "updated_at")` (incremental refresh; add `deletes = FALSE` when rows
#'   are never deleted).
#' @param threads,memory_limit DuckDB limits per R process. Keep `threads` x
#'   app processes at or below the server's cores minus what PostgreSQL needs.
#' @return `brass_analytics_setup()`: the settings, invisibly.
#' @export
#' @examples
#' if (requireNamespace("duckdb", quietly = TRUE)) {
#'   brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#'   brass_execute("CREATE TABLE sales (id INTEGER PRIMARY KEY, day TEXT, amount REAL)")
#'   brass_execute("INSERT INTO sales (day, amount) VALUES ('2027-01-01', 10), ('2027-01-01', 5)")
#'   brass_analytics_setup(tempfile("extracts"), tables = "sales")
#'   brass_analytics_refresh()
#'   brass_analytics("SELECT day, SUM(amount) AS total FROM sales GROUP BY day")
#'   brass_close()
#' }
brass_analytics_setup <- function(dir = Sys.getenv("BRASSDB_ANALYTICS_DIR"), tables, threads = 2L, memory_limit = "1GB") {
  if (is.character(tables)) tables <- stats::setNames(rep(list(NULL), length(tables)), tables)
  if (!is.list(tables) || is.null(names(tables)) || any(!grepl("^[A-Za-z_][A-Za-z0-9_]*$", names(tables))))
    brass_abort("`tables` must name plain tables.", class = "brassdb_config")
  for (t in names(tables)) {
    s <- tables[[t]]
    if (!is.null(s) && (is.null(s$key) || is.null(s$updated)))
      brass_abort(sprintf("Table '%s': an incremental refresh needs both `key` and `updated`.", t), class = "brassdb_config")
    if (!is.null(s)) tables[[t]]$deletes <- !isFALSE(s$deletes)
  }
  if (!is.character(dir) || length(dir) != 1L || !nzchar(dir))
    brass_abort("Give `dir`, or set BRASSDB_ANALYTICS_DIR.", class = "brassdb_config")
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  .brass$analytics <- list(dir = normalizePath(dir), tables = tables, threads = as.integer(threads), memory_limit = memory_limit)
  analytics_close()
  invisible(.brass$analytics)
}

#' @rdname brass_analytics_setup
#' @param only Refresh these tables only (default: all).
#' @param full `TRUE` forces a full refresh of incremental tables.
#' @param chunk Rows read from the database per round trip.
#' @param pool Pool to read from: a login that sees every clinic.
#' @return `brass_analytics_refresh()`: one row per table with `rows`,
#'   `changed` (rows read), `deleted` (rows dropped because they are gone
#'   from the database), `mode` and `seconds`.
#' @export
brass_analytics_refresh <- function(only = NULL, full = FALSE, chunk = 50000L, pool = "default") {
  a <- analytics_settings()
  analytics_need_duckdb()
  tabs <- names(a$tables)
  if (!is.null(only)) tabs <- intersect(tabs, only)
  out <- lapply(tabs, function(t) {
    t0 <- Sys.time()
    spec <- a$tables[[t]]
    target <- file.path(a$dir, paste0(t, ".parquet"))
    meta <- analytics_meta(a$dir)
    incremental <- !is.null(spec) && !full && file.exists(target) && !is.null(meta[[t]]$watermark)
    sql <- if (incremental) sprintf("SELECT * FROM %s WHERE %s > ?", brass_ident(t, pool = pool), brass_ident(spec$updated, pool = pool))
           else sprintf("SELECT * FROM %s", brass_ident(t, pool = pool))
    params <- if (incremental) list(meta[[t]]$watermark) else NULL
    dd <- analytics_writer()
    on.exit(DBI::dbDisconnect(dd, shutdown = TRUE), add = TRUE)
    n <- analytics_pull(sql, params, dd, "fresh", chunk, pool)
    tmp <- paste0(target, ".tmp-", Sys.getpid())
    deleted <- 0
    if (incremental) {
      # replace changed rows, keep the rest; with `deletes`, keep only keys
      # that still exist in the database
      keep <- ""
      if (isTRUE(spec$deletes)) {
        analytics_pull(sprintf("SELECT %s FROM %s", brass_ident(spec$key, pool = pool), brass_ident(t, pool = pool)),
                       NULL, dd, "live_keys", max(chunk, 200000L), pool)
        deleted <- DBI::dbGetQuery(dd, sprintf(
          "SELECT COUNT(*) AS n FROM read_parquet('%s') WHERE %s NOT IN (SELECT %s FROM live_keys)",
          sq(target), dq(spec$key), dq(spec$key)))$n
        keep <- sprintf(" AND %s IN (SELECT %s FROM live_keys)", dq(spec$key), dq(spec$key))
      }
      DBI::dbExecute(dd, sprintf(
        "COPY (SELECT * FROM read_parquet('%s') WHERE %s NOT IN (SELECT %s FROM fresh)%s UNION ALL BY NAME SELECT * FROM fresh) TO '%s' (FORMAT parquet)",
        sq(target), dq(spec$key), dq(spec$key), keep, sq(tmp)))
    } else {
      DBI::dbExecute(dd, sprintf("COPY fresh TO '%s' (FORMAT parquet)", sq(tmp)))
    }
    if (!file.rename(tmp, target)) brass_abort(paste("Could not replace", target), class = "brassdb_analytics")
    total <- DBI::dbGetQuery(dd, sprintf("SELECT COUNT(*) AS n FROM read_parquet('%s')", sq(target)))$n
    wm <- if (!is.null(spec)) {
      m <- DBI::dbGetQuery(dd, sprintf("SELECT CAST(MAX(%s) AS VARCHAR) AS m FROM read_parquet('%s')", dq(spec$updated), sq(target)))$m
      if (is.na(m)) NULL else m
    } else NULL
    analytics_meta_set(a$dir, t, list(refreshed_at = utc_now(), rows = as.numeric(total), watermark = wm))
    data.frame(table = t, rows = as.numeric(total), changed = as.numeric(n), deleted = as.numeric(deleted),
               mode = if (incremental) "incremental" else "full",
               seconds = round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 3), stringsAsFactors = FALSE)
  })
  analytics_close()   # readers re-open their views on the new files
  do.call(rbind, out)
}

#' @rdname brass_analytics_setup
#' @param sql,params Query and parameters (`?` placeholders).
#' @param all_clinics `TRUE` to see every clinic's rows (consolidated reports).
#' @param fallback Run on PostgreSQL's report pool when DuckDB cannot answer.
#' @param cache Reuse the result of the same query and parameters until an
#'   extract changes, so a dashboard opened by many users costs one query per
#'   refresh. Results are kept per R process, at most 200 of them.
#' @return `brass_analytics()`: a data frame, with attribute `engine`
#'   (`"duckdb"` or the pool's engine).
#' @export
brass_analytics <- function(sql, params = NULL, all_clinics = FALSE, fallback = TRUE, cache = TRUE, pool = "default") {
  a <- .brass$analytics
  ready <- !is.null(a) && requireNamespace("duckdb", quietly = TRUE) && length(analytics_tables_present(a))
  if (ready) {
    clinic <- if (isTRUE(all_clinics)) NA_integer_ else tryCatch(brass_clinic_id(pool), error = function(e) NA_integer_)
    key <- if (isTRUE(cache)) paste(c(sql, deparse(params)), collapse = "\u001f") else NULL
    hit <- if (!is.null(key)) analytics_cache_get(analytics_stamp(a, clinic), key) else NULL
    if (!is.null(hit)) return(hit)
    res <- tryCatch({
      con <- analytics_reader(a, clinic)
      t0 <- Sys.time()
      r <- if (length(params)) DBI::dbGetQuery(con, sql, params = normalise_params(params)) else DBI::dbGetQuery(con, sql)
      analytics_count(as.numeric(difftime(Sys.time(), t0, units = "secs")) * 1000)
      r <- structure(r, engine = "duckdb")
      if (!is.null(key)) analytics_cache_set(.brass$analytics_reader$stamp, key, r)
      r
    }, error = function(e) e)
    if (!inherits(res, "error")) return(res)
    if (!isTRUE(fallback)) brass_abort("Analytics query failed on DuckDB.", class = "brassdb_analytics", parent = res)
  } else if (!isTRUE(fallback)) {
    brass_abort("Analytics is not set up (brass_analytics_setup()), or duckdb is not installed.", class = "brassdb_analytics")
  }
  r <- brass_with_workload("report", function() brass_query(sql, params, pool = pool))
  structure(r, engine = get_ctx(pool)$engine)
}

#' @rdname brass_analytics_setup
#' @return `brass_analytics_freshness()`: one row per table with `rows`,
#'   `refreshed_at` and `age_s`.
#' @export
brass_analytics_freshness <- function() {
  a <- analytics_settings()
  meta <- analytics_meta(a$dir)
  do.call(rbind, lapply(names(a$tables), function(t) {
    m <- meta[[t]]
    at <- if (is.null(m)) NA_character_ else m$refreshed_at
    age <- if (is.na(at)) NA_real_ else round(as.numeric(difftime(Sys.time(), as.POSIXct(at, tz = "UTC"), units = "secs")))
    data.frame(table = t, rows = if (is.null(m)) NA_real_ else m$rows, refreshed_at = at, age_s = age, stringsAsFactors = FALSE)
  }))
}

#' @rdname brass_analytics_setup
#' @param keys Also compare keys of incremental tables (reads the key column
#'   of the table and of the extract).
#' @return `brass_analytics_check()`: one row per table with `source_rows`,
#'   `extract_rows`, `missing` (rows in the database, older than the last
#'   refresh, that the extract lacks), `extra` (extract rows whose key is
#'   gone from the database), `status` (`"ok"`, `"stale"`, `"differs"` or
#'   `"no extract"`) and `detail`. Rows added since the last refresh make
#'   the status `"stale"`, which the next refresh clears.
#' @export
brass_analytics_check <- function(keys = TRUE, pool = "default") {
  a <- analytics_settings()
  analytics_need_duckdb()
  meta <- analytics_meta(a$dir)
  dd <- analytics_writer()
  on.exit(DBI::dbDisconnect(dd, shutdown = TRUE), add = TRUE)
  do.call(rbind, lapply(names(a$tables), function(t) {
    spec <- a$tables[[t]]
    target <- file.path(a$dir, paste0(t, ".parquet"))
    src <- as.numeric(brass_query(sprintf("SELECT COUNT(*) AS n FROM %s", brass_ident(t, pool = pool)), pool = pool)$n)
    if (!file.exists(target))
      return(data.frame(table = t, source_rows = src, extract_rows = NA_real_, missing = NA_real_, extra = NA_real_,
                        status = "no extract", detail = "never refreshed", stringsAsFactors = FALSE))
    ext <- as.numeric(DBI::dbGetQuery(dd, sprintf("SELECT COUNT(*) AS n FROM read_parquet('%s')", sq(target)))$n)
    missing <- extra <- NA_real_
    if (keys && !is.null(spec)) {
      wm <- meta[[t]]$watermark
      analytics_pull(sprintf("SELECT %s AS k, %s AS u FROM %s", brass_ident(spec$key, pool = pool),
                             brass_ident(spec$updated, pool = pool), brass_ident(t, pool = pool)),
                     NULL, dd, "src_keys", 200000L, pool)
      old <- if (is.null(wm)) "TRUE" else sprintf("CAST(u AS VARCHAR) <= '%s'", sq(wm))
      missing <- as.numeric(DBI::dbGetQuery(dd, sprintf(
        "SELECT COUNT(*) AS n FROM src_keys WHERE %s AND k NOT IN (SELECT %s FROM read_parquet('%s'))", old, dq(spec$key), sq(target)))$n)
      extra <- as.numeric(DBI::dbGetQuery(dd, sprintf(
        "SELECT COUNT(*) AS n FROM read_parquet('%s') WHERE %s NOT IN (SELECT k FROM src_keys)", sq(target), dq(spec$key)))$n)
    }
    bad <- isTRUE(missing > 0) || isTRUE(extra > 0) || (is.na(extra) && ext > src)
    status <- if (bad) "differs" else if (ext != src) "stale" else "ok"
    detail <- if (bad) {
      if (!is.na(extra)) sprintf("%.0f rows missing from the extract, %.0f rows deleted in the database still in it", missing, extra)
      else sprintf("the extract has %.0f rows, the table %.0f: run brass_analytics_refresh(full = TRUE)", ext, src)
    } else if (ext != src) sprintf("%.0f rows changed since the last refresh", abs(src - ext)) else "same rows"
    data.frame(table = t, source_rows = src, extract_rows = ext, missing = missing, extra = extra,
               status = status, detail = detail, stringsAsFactors = FALSE)
  }))
}

#' @rdname brass_analytics_setup
#' @return `brass_analytics_handler()`: a handler for [brass_outbox_dispatch()]
#'   or [brass_job_worker()] that refreshes the tables named in the event's
#'   payload (`list(tables = ...)`), or all of them.
#' @export
brass_analytics_handler <- function(pool = "default") {
  force(pool)
  function(payload, event) {
    only <- payload$tables %||% NULL
    r <- brass_analytics_refresh(only = only, pool = pool)
    list(tables = r$table, rows = r$rows)
  }
}

# ---- internals ----

dq <- function(x) paste0('"', gsub('"', '""', x), '"')
sq <- function(x) gsub("'", "''", x, fixed = TRUE)

analytics_settings <- function() {
  a <- .brass$analytics
  if (is.null(a)) brass_abort("Call brass_analytics_setup() first.", class = "brassdb_analytics")
  a
}

analytics_need_duckdb <- function() {
  if (!requireNamespace("duckdb", quietly = TRUE))
    brass_abort("Analytics extracts need the duckdb package.", class = "brassdb_analytics")
}

analytics_tables_present <- function(a) {
  t <- names(a$tables)
  t[file.exists(file.path(a$dir, paste0(t, ".parquet")))]
}

analytics_writer <- function() {
  a <- .brass$analytics
  con <- DBI::dbConnect(duckdb::duckdb(shared_home = FALSE))
  DBI::dbExecute(con, sprintf("SET threads = %d", max(1L, a$threads)))
  DBI::dbExecute(con, sprintf("SET memory_limit = '%s'", a$memory_limit))
  con
}

# Read `sql` from the pool in chunks into DuckDB table `name`.
analytics_pull <- function(sql, params, dd, name, chunk, pool) {
  ctx <- get_ctx(pool)
  sql_engine <- if (ctx$engine == "postgres") to_dollar_placeholders(sql) else sql
  n <- 0
  first <- TRUE
  with_connection(ctx, function(con) {
    res <- if (length(params)) DBI::dbSendQuery(con, sql_engine, params = normalise_params(params)) else DBI::dbSendQuery(con, sql_engine)
    on.exit(DBI::dbClearResult(res), add = TRUE)
    repeat {
      df <- DBI::dbFetch(res, n = chunk)
      if (first) {
        duckdb::duckdb_register(dd, "chunk_in", df)
        DBI::dbExecute(dd, sprintf("CREATE OR REPLACE TABLE %s AS SELECT * FROM chunk_in", name))
        duckdb::duckdb_unregister(dd, "chunk_in")
        first <<- FALSE
      } else if (nrow(df)) {
        duckdb::duckdb_register(dd, "chunk_in", df)
        DBI::dbExecute(dd, sprintf("INSERT INTO %s SELECT * FROM chunk_in", name))
        duckdb::duckdb_unregister(dd, "chunk_in")
      }
      n <<- n + nrow(df)
      if (DBI::dbHasCompleted(res) || !nrow(df)) break
    }
  })
  n
}

analytics_meta_file <- function(dir) file.path(dir, "brass_extracts.json")

analytics_meta <- function(dir) {
  f <- analytics_meta_file(dir)
  if (!file.exists(f)) return(list())
  tryCatch(jsonlite::fromJSON(f, simplifyVector = FALSE), error = function(e) list())
}

analytics_meta_set <- function(dir, table, value) {
  m <- analytics_meta(dir)
  m[[table]] <- value
  tmp <- paste0(analytics_meta_file(dir), ".tmp-", Sys.getpid())
  writeLines(jsonlite::toJSON(m, auto_unbox = TRUE, null = "null", pretty = TRUE), tmp)
  file.rename(tmp, analytics_meta_file(dir))
}

# One in-memory DuckDB per R process, with a view per extract; re-built when
# the extracts or the clinic change.
analytics_stamp <- function(a, clinic) {
  files <- file.path(a$dir, paste0(analytics_tables_present(a), ".parquet"))
  paste(c(files, sprintf("%.6f", as.numeric(file.mtime(files))), clinic), collapse = "|")
}

analytics_cache_get <- function(stamp, key) {
  c <- .brass$analytics_cache
  if (is.null(c) || !identical(c$stamp, stamp)) return(NULL)
  r <- c$entries[[key]]
  if (!is.null(r)) { m <- .brass$analytics_metrics %||% list(queries = 0, ms = numeric()); m$cache_hits <- (m$cache_hits %||% 0) + 1; .brass$analytics_metrics <- m }
  r
}

analytics_cache_set <- function(stamp, key, value) {
  c <- .brass$analytics_cache
  if (is.null(c) || !identical(c$stamp, stamp) || length(c$entries) >= 200L) c <- list(stamp = stamp, entries = list())
  c$entries[[key]] <- value
  .brass$analytics_cache <- c
}

analytics_reader <- function(a, clinic, locked = FALSE) {
  slot <- if (isTRUE(locked)) "analytics_ask_reader" else "analytics_reader"
  stamp <- analytics_stamp(a, clinic)
  r <- .brass[[slot]]
  if (!is.null(r) && identical(r$stamp, stamp) && DBI::dbIsValid(r$con)) return(r$con)
  if (!is.null(r)) try(DBI::dbDisconnect(r$con, shutdown = TRUE), silent = TRUE)
  .brass[[slot]] <- NULL
  if (!isTRUE(locked)) .brass$analytics_cache <- NULL
  con <- analytics_writer()
  for (t in analytics_tables_present(a)) {
    f <- file.path(a$dir, paste0(t, ".parquet"))
    cols <- DBI::dbGetQuery(con, sprintf("SELECT name FROM parquet_schema('%s')", sq(f)))$name
    filter <- if (!is.na(clinic) && "clinic_id" %in% cols) sprintf(" WHERE clinic_id = %d", as.integer(clinic)) else ""
    DBI::dbExecute(con, sprintf("CREATE OR REPLACE VIEW %s AS SELECT * FROM read_parquet('%s')%s", dq(t), sq(f), filter))
  }
  if (isTRUE(locked)) {
    # the assistant's reader: only the extracts can be read, no extension is
    # loaded, and the settings cannot be changed back
    DBI::dbExecute(con, "CREATE SCHEMA IF NOT EXISTS brass_ask")
    DBI::dbExecute(con, sprintf("SET allowed_directories = ['%s']", sq(paste0(sub("[/\\\\]+$", "", a$dir), "/"))))
    for (s in c("SET enable_external_access = false", "SET autoinstall_known_extensions = false",
                "SET autoload_known_extensions = false", "SET lock_configuration = true"))
      DBI::dbExecute(con, s)
  }
  .brass[[slot]] <- list(con = con, stamp = stamp)
  con
}

analytics_close <- function() {
  for (slot in c("analytics_reader", "analytics_ask_reader")) {
    r <- .brass[[slot]]
    if (!is.null(r)) try(DBI::dbDisconnect(r$con, shutdown = TRUE), silent = TRUE)
    .brass[[slot]] <- NULL
  }
  .brass$analytics_cache <- NULL
  invisible()
}

analytics_count <- function(ms) {
  m <- .brass$analytics_metrics %||% list(queries = 0, ms = numeric())
  m$queries <- m$queries + 1
  m$ms <- utils::tail(c(m$ms, ms), 1000)
  .brass$analytics_metrics <- m
}
