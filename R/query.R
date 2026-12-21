#' Run parameterised SQL
#'
#' `brass_query()` returns rows as a data frame; `brass_execute()` returns the
#' number of rows affected. Values always travel as parameters, never inside
#' the SQL text. Write placeholders as `?` on every engine: BrassDB rewrites
#' them to `$1, $2, ...` for PostgreSQL.
#'
#' Outside a transaction, a statement that fails with a busy, deadlock or
#' serialization error is retried up to `max_retries` times. Inside
#' [brass_transaction()] the error goes to the transaction, which retries as a
#' whole.
#'
#' @param sql SQL text with `?` placeholders.
#' @param params A list or vector of values, one per placeholder.
#' @param pool Pool name.
#' @return `brass_query()`: a data frame. `brass_execute()`: an integer row count.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_execute("CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)")
#' brass_execute("INSERT INTO t (v) VALUES (?)", list("a"))
#' brass_query("SELECT * FROM t WHERE v = ?", list("a"))
#' brass_close()
brass_query <- function(sql, params = NULL, pool = "default") {
  run_statement(get_ctx(pool), sql, params, DBI::dbGetQuery, "query")
}

#' @rdname brass_query
#' @export
brass_execute <- function(sql, params = NULL, pool = "default") {
  run_statement(get_ctx(pool), sql, params, DBI::dbExecute, "execute")
}

#' Insert one row and return its new key
#'
#' Builds `INSERT ... RETURNING` with quoted identifiers and parameters, which
#' works on SQLite (3.35 or later) and PostgreSQL. It replaces
#' `SELECT last_insert_rowid()`, which is SQLite-only and unsafe on a shared
#' connection.
#'
#' @param table Table name.
#' @param values A named list (or one-row data frame) of column values.
#' @param key Column to return, usually the identity column.
#' @param pool Pool name.
#' @return The value of `key` for the new row.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_execute("CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)")
#' id <- brass_insert("t", list(v = "a"))
#' brass_query("SELECT * FROM t WHERE id = ?", list(id))
#' brass_close()
brass_insert <- function(table, values, key = "id", pool = "default") {
  ctx <- get_ctx(pool)
  values <- as.list(values)
  if (!length(values) || is.null(names(values)) || any(!nzchar(names(values))))
    brass_abort("`values` must be a named list of column values.", class = "brassdb_sql")
  values <- lapply(values, function(v) if (is.null(v)) NA else v)
  sql <- with_connection(ctx, function(con) sprintf(
    "INSERT INTO %s (%s) VALUES (%s) RETURNING %s",
    DBI::dbQuoteIdentifier(con, table),
    paste(DBI::dbQuoteIdentifier(con, names(values)), collapse = ", "),
    paste(rep("?", length(values)), collapse = ", "),
    DBI::dbQuoteIdentifier(con, key)))
  res <- run_statement(ctx, sql, unname(values), DBI::dbGetQuery, "insert")
  res[[1]][1]
}

#' Quote an identifier for the pool's engine
#'
#' Use for table or column names that come from code paths you do not fully
#' control. Values never go through this; they go in `params`.
#'
#' @param x Character vector of identifiers.
#' @param pool Pool name.
#' @return A character vector of quoted identifiers.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_ident("order")
#' brass_close()
brass_ident <- function(x, pool = "default") {
  with_connection(get_ctx(pool), function(con) as.character(DBI::dbQuoteIdentifier(con, x)))
}

run_statement <- function(ctx, sql, params, fun, what) {
  if (!is.character(sql) || length(sql) != 1 || !nzchar(sql))
    brass_abort("`sql` must be a single string.", class = "brassdb_sql")
  sql_engine <- if (ctx$engine == "postgres") to_dollar_placeholders(sql) else sql
  params <- normalise_params(params)
  once <- function() with_connection(ctx, function(con) {
    t0 <- Sys.time()
    out <- tryCatch(
      if (length(params)) fun(con, sql_engine, params = params) else fun(con, sql_engine),
      error = function(e) rethrow_classified(e, ctx, what)
    )
    metrics_query(ctx$name, as.numeric(difftime(Sys.time(), t0, units = "secs")) * 1000)
    out
  })
  if (!is.null(ctx$tx_con)) return(once())
  # a read is tried once more on a fresh connection when the first was lost
  # (a database restart, a dropped network link); a write never is, because
  # it may have been applied before the link dropped
  with_retry(ctx, once, retry_connection = identical(what, "query"))
}

normalise_params <- function(params) {
  if (is.null(params) || !length(params)) return(NULL)
  params <- as.list(params)
  lapply(params, function(v) if (is.null(v)) NA else v)
}

# Rewrite ? placeholders as $1, $2, ... outside string literals, quoted
# identifiers and comments.
to_dollar_placeholders <- function(sql) {
  chars <- strsplit(sql, "", fixed = TRUE)[[1]]
  n <- length(chars)
  out <- character(n)
  k <- 0L
  i <- 1L
  state <- "code"
  while (i <= n) {
    ch <- chars[i]
    nxt <- if (i < n) chars[i + 1] else ""
    if (state == "code") {
      if (ch == "'") state <- "single"
      else if (ch == '"') state <- "double"
      else if (ch == "-" && nxt == "-") state <- "line"
      else if (ch == "/" && nxt == "*") state <- "block"
      else if (ch == "?") { k <- k + 1L; ch <- paste0("$", k) }
    } else if (state == "single" && ch == "'") state <- "code"
    else if (state == "double" && ch == '"') state <- "code"
    else if (state == "line" && ch == "\n") state <- "code"
    else if (state == "block" && ch == "*" && nxt == "/") { out[i] <- ch; out[i + 1] <- nxt; i <- i + 2L; state <- "code"; next }
    out[i] <- ch
    i <- i + 1L
  }
  paste(out, collapse = "")
}

# Bounded retry with exponential backoff and jitter, only for retryable classes
with_retry <- function(ctx, f, retry_connection = FALSE) {
  max_retries <- ctx$config$max_retries
  attempt <- 0L
  reconnected <- FALSE
  repeat {
    res <- tryCatch(f(), brassdb_error = function(e) e)
    if (!inherits(res, "brassdb_error")) return(res)
    if (retry_connection && !reconnected && inherits(res, "brassdb_connection")) {
      reconnected <- TRUE
      metrics_retry(ctx$name)
      next
    }
    if (!inherits(res, retryable_classes) || attempt >= max_retries) stop(res)
    attempt <- attempt + 1L
    metrics_retry(ctx$name)
    delay <- ctx$config$retry_base_ms * 2^(attempt - 1) * stats::runif(1, 0.5, 1.5)
    Sys.sleep(delay / 1000)
  }
}
