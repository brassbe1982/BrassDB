#' Load many rows at once
#'
#' `brass_bulk_insert()` adds the rows of a data frame to a table in one
#' transaction: all of them or none. On PostgreSQL it streams them with
#' `COPY ... FROM STDIN`, the fastest way into the server (tens of thousands
#' of rows a second from R); on SQLite it uses one prepared `INSERT` inside a
#' single write transaction. Use it for imports, migrations of a legacy
#' system and nightly loads, never row by row in a loop.
#'
#' PostgreSQL does not allow COPY into a table under row-level security
#' ([brass_clinic_scope()]) for a login the policy applies to: there the rows
#' go as multi-row `INSERT` statements, still checked against the policy, so
#' a row of another clinic stops the whole load. Columns of `data` must exist
#' in the table; columns the table has and `data` lacks take their default.
#'
#' Inside [brass_transaction()] the load joins the open transaction.
#'
#' @param table Table name.
#' @param data A data frame.
#' @param chunk Rows sent per round trip.
#' @param pool Pool name.
#' @return The number of rows added, invisibly.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_execute("CREATE TABLE readings (id INTEGER PRIMARY KEY, device TEXT, value REAL)")
#' brass_bulk_insert("readings", data.frame(device = "a", value = runif(1000)))
#' brass_query("SELECT COUNT(*) AS n FROM readings")
#' brass_close()
brass_bulk_insert <- function(table, data, chunk = 50000L, pool = "default") {
  if (!is.character(table) || length(table) != 1 || !nzchar(table))
    brass_abort("`table` must be one table name.", class = "brassdb_config")
  if (!is.data.frame(data)) brass_abort("`data` must be a data frame.", class = "brassdb_config")
  if (!nrow(data)) return(invisible(0L))
  if (anyDuplicated(tolower(names(data))) || any(!nzchar(names(data))))
    brass_abort("`data` needs distinct, non-empty column names.", class = "brassdb_config")
  chunk <- max(1L, as.integer(chunk))
  ctx <- get_ctx(pool)
  # dates and times as the engine expects them; factors as text
  for (n in names(data)) {
    if (is.factor(data[[n]])) data[[n]] <- as.character(data[[n]])
    if (ctx$engine == "sqlite" && inherits(data[[n]], "POSIXt")) data[[n]] <- format(data[[n]], "%Y-%m-%d %H:%M:%S", tz = "UTC")
    if (ctx$engine == "sqlite" && inherits(data[[n]], "Date")) data[[n]] <- format(data[[n]], "%Y-%m-%d")
  }
  t0 <- Sys.time()
  load <- function() with_connection(ctx, function(con) {
    have <- tolower(DBI::dbListFields(con, table))
    extra <- setdiff(tolower(names(data)), have)
    if (length(extra)) brass_abort(sprintf("Table %s has no column %s.", table, paste(extra, collapse = ", ")), class = "brassdb_sql")
    copy <- ctx$engine == "postgres" && !bulk_rls_applies(con, table)
    step <- if (ctx$engine == "postgres" && !copy) min(chunk, 5000L) else chunk
    for (s in seq(1L, nrow(data), by = step)) {
      part <- data[s:min(nrow(data), s + step - 1L), , drop = FALSE]
      tryCatch(if (ctx$engine == "postgres") DBI::dbAppendTable(con, table, part, copy = copy) else DBI::dbAppendTable(con, table, part),
               error = function(e) rethrow_classified(e, ctx, "bulk insert"))
    }
    nrow(data)
  })
  n <- brass_transaction(load, pool = pool)
  metrics_query(ctx$name, as.numeric(difftime(Sys.time(), t0, units = "secs")) * 1000)
  invisible(as.integer(n))
}

# Is the current login subject to a row-level security policy on `table`?
# (Then PostgreSQL refuses COPY FROM.)
bulk_rls_applies <- function(con, table) {
  r <- DBI::dbGetQuery(con, "SELECT c.relrowsecurity AS rls, c.relforcerowsecurity AS force,
                                    pg_has_role(c.relowner, 'MEMBER') AS owner, r.rolbypassrls AS bypass, r.rolsuper AS super
                             FROM pg_class c, pg_roles r WHERE c.oid = to_regclass($1) AND r.rolname = current_user",
                       params = list(as.character(DBI::dbQuoteIdentifier(con, table))))
  if (!nrow(r)) return(FALSE)
  isTRUE(r$rls) && !isTRUE(r$bypass) && !isTRUE(r$super) && (!isTRUE(r$owner) || isTRUE(r$force))
}
