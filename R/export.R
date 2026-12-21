#' Exports as background jobs
#'
#' A user asks for "all invoices of 2027 as Excel"; the app should not freeze
#' while that runs. `brass_export()` queues a job and returns at once. The job
#' worker, with [brass_export_handler()] among its handlers, runs the query on
#' the report workload pool (falling back to the main pool), writes the file
#' and saves it in the document store, where [brass_document_get()] serves it
#' like any other document, with the same clinic scoping, access rule and
#' checksum. The job's result holds the document id.
#'
#' The job runs as the user who asked and, on PostgreSQL, in their clinic
#' (see [brass_job_worker()]), so an export never holds rows they could not
#' see on screen.
#'
#' Formats: `"csv"` (UTF-8 with a byte order mark, so Excel shows accents;
#' a text cell that starts with `=`, `+`, `-` or `@` gets a `'` in front so a
#' spreadsheet does not run it as a formula),
#' `"xlsx"` (needs the writexl package), `"parquet"` (needs duckdb; for
#' analysis in R, Python or DuckDB).
#'
#' @param sql,params The query.
#' @param format `"csv"`, `"xlsx"` or `"parquet"`.
#' @param name File name shown to the user, without extension.
#' @param engine `"database"` (the report pool) or `"analytics"` (DuckDB
#'   extracts through [brass_analytics()]).
#' @param pool Pool name.
#' @return `brass_export()`: the job id.
#' @export
#' @examples
#' if (requireNamespace("writexl", quietly = TRUE)) {
#'   brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#'   brass_job_setup(); brass_document_setup()
#'   brass_execute("CREATE TABLE invoices (id INTEGER PRIMARY KEY, total REAL)")
#'   brass_execute("INSERT INTO invoices (total) VALUES (1000), (2500)")
#'   job <- brass_export("SELECT * FROM invoices", format = "xlsx", name = "invoices")
#'   options(brassdb.document_root = tempfile("store"))
#'   brass_job_worker(list(brass_export = brass_export_handler()), idle_exit = 0)
#'   brass_export_result(job)
#'   brass_close()
#' }
brass_export <- function(sql, params = NULL, format = c("csv", "xlsx", "parquet"), name = "export",
                         engine = c("database", "analytics"), pool = "default") {
  format <- match.arg(format); engine <- match.arg(engine)
  if (!is.character(sql) || length(sql) != 1 || !nzchar(sql)) brass_abort("`sql` must be a single string.", class = "brassdb_sql")
  if (!grepl("^[[:alnum:] ._-]{1,80}$", name)) brass_abort("`name` may hold letters, digits, spaces, '.', '_' and '-' (80 at most).", class = "brassdb_config")
  export_check_format(format)
  brass_job_submit("brass_export", list(sql = sql, params = params, format = format, name = name, engine = engine), pool = pool)
}

#' @rdname brass_export
#' @param store Document store folder (default: the store's usual setting).
#' @param max_rows Refuse exports larger than this.
#' @return `brass_export_handler()`: a job handler.
#' @export
brass_export_handler <- function(store = NULL, max_rows = 1e6, pool = "default") {
  force(store); force(max_rows); force(pool)
  function(payload, job = NULL) {
    export_check_format(payload$format)
    params <- payload$params
    data <- if (identical(payload$engine, "analytics")) {
      brass_analytics(payload$sql, params, pool = pool)
    } else {
      run <- function() brass_query(payload$sql, params, pool = pool)
      if (paste0(pool, "@report") %in% brass_pools()) brass_with_workload("report", run) else run()
    }
    if (nrow(data) > max_rows) stop(sprintf("The export has %d rows; the limit is %d.", nrow(data), as.integer(max_rows)))
    data <- as.data.frame(data)
    path <- tempfile(fileext = paste0(".", payload$format))
    on.exit(unlink(path), add = TRUE)
    export_write(data, path, payload$format)
    d <- brass_document_put(path, original_name = paste0(payload$name, ".", payload$format), category = "export",
                            owner_type = "job", owner_id = if (is.null(job)) NA_character_ else as.character(job$id),
                            store = store, pool = pool)
    list(document_id = d$id, rows = nrow(data), bytes = d$size_bytes, file = d$original_name)
  }
}

#' @rdname brass_export
#' @param id Job id from `brass_export()`.
#' @return `brass_export_result()`: a list with `status` and, once done,
#'   `document_id`, `rows`, `bytes` and `file`.
#' @export
brass_export_result <- function(id, pool = "default") {
  s <- brass_job_status(id, pool = pool)
  if (!nrow(s)) brass_abort(paste("No job", id), class = "brassdb_config")
  out <- list(status = s$status)
  if (identical(s$status, "done")) out <- c(out, brass_job_result(id, pool = pool))
  if (!is.null(s$error) && !is.na(s$error)) out$error <- s$error
  out
}

# ---- internals ----

export_check_format <- function(format) {
  if (!format %in% c("csv", "xlsx", "parquet")) brass_abort(paste("Unknown export format:", format), class = "brassdb_config")
  if (format == "xlsx" && !requireNamespace("writexl", quietly = TRUE))
    brass_abort("Excel exports need the writexl package.", class = "brassdb_config")
  if (format == "parquet" && !requireNamespace("duckdb", quietly = TRUE))
    brass_abort("Parquet exports need the duckdb package.", class = "brassdb_config")
  invisible(TRUE)
}

# A text cell that starts with = + - @ (or a tab or carriage return) runs as a
# formula when the file is opened in a spreadsheet: put a ' in front, as
# OWASP advises. Plain numbers written as text ("-12.5") are left as they are.
csv_neutralise <- function(data) {
  for (n in names(data)) if (is.character(data[[n]]) || is.factor(data[[n]])) {
    x <- as.character(data[[n]])
    risky <- !is.na(x) & grepl("^[=+@\t\r-]", x) & !grepl("^[-+]?[0-9]+([.,][0-9]+)?$", x)
    x[risky] <- paste0("'", x[risky])
    data[[n]] <- x
  }
  data
}

export_write <- function(data, path, format) {
  # dates and times as text the user reads, not R's internal numbers
  for (n in names(data)) if (inherits(data[[n]], "POSIXt")) data[[n]] <- format(data[[n]], "%Y-%m-%d %H:%M:%S")
  switch(format,
    csv = {
      con <- file(path, open = "wb")
      on.exit(close(con), add = TRUE)
      writeBin(as.raw(c(0xEF, 0xBB, 0xBF)), con)
      utils::write.csv(csv_neutralise(data), con, row.names = FALSE, na = "", fileEncoding = "UTF-8")
    },
    xlsx = writexl::write_xlsx(data, path),
    parquet = {
      dd <- DBI::dbConnect(duckdb::duckdb(shared_home = FALSE))
      on.exit(DBI::dbDisconnect(dd, shutdown = TRUE), add = TRUE)
      duckdb::duckdb_register(dd, "brass_export_data", data)
      DBI::dbExecute(dd, sprintf("COPY brass_export_data TO '%s' (FORMAT PARQUET)", sq(path)))
    })
  invisible(path)
}
