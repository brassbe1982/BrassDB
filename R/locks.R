#' Lock one key for the rest of a transaction
#'
#' Orders the transactions that touch the same thing (an invoice series, a
#' patient's account, a stock item) without making every writer wait. Two
#' transactions that lock the same `key` run one after the other; transactions
#' with different keys run side by side. The lock is released at commit or
#' rollback.
#'
#' On PostgreSQL this is `pg_advisory_xact_lock()` on a 64-bit hash of `key`.
#' On SQLite it does nothing: `BEGIN IMMEDIATE` already lets one writer in at
#' a time.
#'
#' Use it with `brass_config(write_lock = "none")`, which drops the
#' database-wide lock that SQLite-style code needs.
#'
#' @param key A string naming what is locked, for example `"invoice:2027"` or
#'   `paste0("patient:", id)`.
#' @param pool Pool name.
#' @return `TRUE` invisibly.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_transaction(function() {
#'   brass_lock("invoice:2027")
#'   # read the last number and write the next one
#' })
#' brass_close()
brass_lock <- function(key, pool = "default") {
  if (!is.character(key) || length(key) != 1 || !nzchar(key))
    brass_abort("`key` must be a single non-empty string.", class = "brassdb_config")
  ctx <- get_ctx(pool)
  if (is.null(ctx$tx_con))
    brass_abort("brass_lock() must run inside brass_transaction().", class = "brassdb_config")
  if (ctx$engine == "postgres")
    tx_exec(ctx, ctx$tx_con, sprintf("SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))",
                                     DBI::dbQuoteString(ctx$tx_con, key)))
  invisible(TRUE)
}

#' Gap-free numbers for invoices, receipts and other series
#'
#' Returns the next number of `series` and records it in the same
#' transaction. Two sessions never get the same number, and a rolled-back
#' transaction gives its number back, so the series has no gaps (accounting
#' rules such as OHADA require that of invoice numbers). Only transactions on
#' the same series wait for each other.
#'
#' This replaces `SELECT MAX(number) + 1`, which is safe on SQLite only
#' because SQLite lets one writer in at a time.
#'
#' The counters live in `brass_counters` (`series`, `value`, `updated_at`),
#' created on first use. A new series starts at `start`.
#'
#' @param series Name of the series, for example `"invoice:2027"`.
#' @param start First number of a new series.
#' @param pool Pool name.
#' @return The number, a double.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_transaction(function() brass_next_number("receipt"))
#' brass_transaction(function() brass_next_number("receipt"))
#' brass_close()
brass_next_number <- function(series, start = 1, pool = "default") {
  if (!is.character(series) || length(series) != 1 || !nzchar(series))
    brass_abort("`series` must be a single non-empty string.", class = "brassdb_config")
  ctx <- get_ctx(pool)
  if (is.null(ctx$tx_con))
    brass_abort("brass_next_number() must run inside brass_transaction(), so the number and the record it numbers commit together.",
                class = "brassdb_config")
  counters_setup(ctx)
  now <- utc_now()
  # one statement: insert the series at `start`, or raise its value by one.
  # The row lock it takes is held to commit, so the next caller waits for it.
  res <- run_statement(ctx, paste(
    "INSERT INTO brass_counters (series, value, updated_at) VALUES (?, ?, ?)",
    "ON CONFLICT (series) DO UPDATE SET value = brass_counters.value + 1, updated_at = excluded.updated_at",
    "RETURNING value"), list(series, as.numeric(start), now), DBI::dbGetQuery, "next_number")
  as.numeric(res$value[1])
}

counters_setup <- function(ctx) {
  if (isTRUE(ctx$counters_ready)) return(invisible())
  type <- if (ctx$engine == "postgres") "BIGINT" else "INTEGER"
  # created outside the caller's transaction, so a rollback keeps the table
  ddl <- sprintf("CREATE TABLE IF NOT EXISTS brass_counters (series TEXT PRIMARY KEY, value %s NOT NULL, updated_at TEXT NOT NULL)", type)
  exists <- with_connection(ctx, function(con) DBI::dbExistsTable(con, "brass_counters"))
  if (!exists) {
    if (ctx$engine == "postgres") {
      con <- checkout(ctx)
      on.exit(pool_return(ctx, con), add = TRUE)
      DBI::dbExecute(con, ddl)
    } else {
      run_statement(ctx, ddl, NULL, DBI::dbExecute, "counters_setup")
    }
  }
  ctx$counters_ready <- TRUE
  invisible()
}

#' Find code that relies on one writer at a time
#'
#' Before an app moves from `write_lock = "database"` to `"none"`, every place
#' that reads a value and then writes from it must take a [brass_lock()] or
#' use [brass_next_number()]. This scan lists the usual suspects in R and SQL
#' files: `MAX(...) + 1` numbering, `COUNT(*) + 1`, `last_insert_rowid()`,
#' and balances read then written (`SELECT ... balance` followed by
#' `UPDATE ... balance`). It is a reading list, not a proof: review each hit.
#'
#' @param dir Folder to scan, recursively.
#' @param pattern File name pattern.
#' @return A data frame with `file`, `line`, `kind` and `code`.
#' @export
#' @examples
#' dir <- file.path(tempdir(), "scan-example")
#' dir.create(dir, showWarnings = FALSE)
#' writeLines('n <- DBI::dbGetQuery(con, "SELECT MAX(number) + 1 FROM invoices")',
#'            file.path(dir, "invoices.R"))
#' brass_scan_serial_patterns(dir)
brass_scan_serial_patterns <- function(dir, pattern = "\\.(R|r|sql)$") {
  files <- list.files(dir, pattern = pattern, recursive = TRUE, full.names = TRUE)
  rules <- c(
    max_plus_one = "MAX\\s*\\([^)]*\\)\\s*(,\\s*0\\s*\\)\\s*)?\\+\\s*1",
    count_plus_one = "COUNT\\s*\\(\\s*\\*\\s*\\)\\s*\\+\\s*1",
    last_insert_rowid = "last_insert_rowid",
    read_then_write_balance = "SELECT[^;]*\\b(balance|solde|stock|quantity)\\b"
  )
  out <- list()
  for (f in files) {
    lines <- tryCatch(readLines(f, warn = FALSE, encoding = "UTF-8"), error = function(e) character())
    for (k in names(rules)) {
      hit <- grep(rules[[k]], lines, ignore.case = TRUE, perl = TRUE)
      if (length(hit)) out[[length(out) + 1]] <- data.frame(
        file = f, line = hit, kind = k, code = trimws(substr(lines[hit], 1, 160)), stringsAsFactors = FALSE)
    }
  }
  if (!length(out)) return(data.frame(file = character(), line = integer(), kind = character(), code = character()))
  res <- do.call(rbind, out)
  res[order(res$file, res$line), , drop = FALSE]
}
