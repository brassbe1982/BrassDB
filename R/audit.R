#' Set the actor for audit rows
#'
#' Every [brass_audit()] call made while `code` runs records this actor. In a
#' 'shiny' app, wrap a handler's work with the logged-in user.
#'
#' @param actor A user name (string), or a list with `username` and optionally `user_id`.
#' @param code A function with no arguments.
#' @return The value of `code`.
#' @export
#' @examples
#' brass_with_actor("caissiere.test", function() brass_actor())
brass_with_actor <- function(actor, code) {
  if (is.character(actor)) actor <- list(username = actor)
  if (!is.list(actor) || is.null(actor$username)) brass_abort("`actor` needs a `username`.", class = "brassdb_config")
  old <- .brass$actor
  .brass$actor <- actor
  on.exit(.brass$actor <- old, add = TRUE)
  code()
}

#' @rdname brass_with_actor
#' @return `brass_actor()`: the current actor list, or `NULL`.
#' @export
brass_actor <- function() .brass$actor

#' Write an audit row in the current transaction
#'
#' Inside [brass_transaction()] the row is written on the transaction's
#' connection, so it commits or rolls back with the change it describes. Errors
#' are never discarded: a failed audit write fails the transaction.
#'
#' The target table is `audit_table` from [brass_config()]. Its columns are
#' those of the CAIMS `audit_log` table, so an existing CAIMS database can
#' use `audit_table = "audit_log"`. [brass_audit_setup()] creates the table
#' when it does not exist.
#'
#' @param action What happened, such as `"payment_recorded"`.
#' @param module Application area, such as `"caisse"`.
#' @param record_id,record_type The record changed.
#' @param old_value,new_value Text describing the change. A named list is
#'   written as `key=value; key=value`.
#' @param success Whether the action succeeded.
#' @param require_transaction If `TRUE`, raise an error when no transaction is open.
#' @param pool Pool name.
#' @return The number of rows written (1), invisibly.
#' @export
brass_audit <- function(action, module, record_id = NULL, record_type = NULL,
                        old_value = NULL, new_value = NULL, success = TRUE,
                        require_transaction = FALSE, pool = "default") {
  ctx <- get_ctx(pool)
  if (isTRUE(require_transaction) && is.null(ctx$tx_con))
    brass_abort("brass_audit() was called outside a transaction.", class = "brassdb_audit")
  actor <- .brass$actor
  ts <- Sys.time()
  ts <- if (ctx$engine == "sqlite") format(ts, "%Y-%m-%d %H:%M:%S", tz = "UTC") else ts
  vals <- list(
    timestamp = ts,
    user_id = as_scalar(actor$user_id, NA_integer_),
    username = as_scalar(actor$username, NA_character_),
    action = action, module = module,
    record_id = as_scalar(record_id, NA_integer_),
    record_type = as_scalar(record_type, NA_character_),
    old_value = as_text(old_value), new_value = as_text(new_value),
    success = if (ctx$engine == "sqlite") as.integer(isTRUE(success)) else isTRUE(success)
  )
  sql <- sprintf("INSERT INTO %s (%s) VALUES (%s)", ctx$config$audit_table,
                 paste(names(vals), collapse = ", "), paste(rep("?", length(vals)), collapse = ", "))
  n <- run_statement(ctx, sql, unname(vals), DBI::dbExecute, "audit")
  invisible(n)
}

#' Create the audit table if it does not exist
#'
#' @param pool Pool name.
#' @return `TRUE` invisibly.
#' @export
brass_audit_setup <- function(pool = "default") {
  ctx <- get_ctx(pool)
  tbl <- ctx$config$audit_table
  ddl <- if (ctx$engine == "sqlite") {
    sprintf("CREATE TABLE IF NOT EXISTS %s (
      id INTEGER PRIMARY KEY AUTOINCREMENT, timestamp TEXT DEFAULT CURRENT_TIMESTAMP,
      user_id INTEGER, username TEXT, action TEXT NOT NULL, module TEXT NOT NULL,
      record_id INTEGER, record_type TEXT, old_value TEXT, new_value TEXT, success INTEGER DEFAULT 1)", tbl)
  } else {
    sprintf("CREATE TABLE IF NOT EXISTS %s (
      id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY, timestamp TIMESTAMPTZ NOT NULL DEFAULT now(),
      user_id BIGINT, username TEXT, action TEXT NOT NULL, module TEXT NOT NULL,
      record_id BIGINT, record_type TEXT, old_value TEXT, new_value TEXT, success BOOLEAN NOT NULL DEFAULT TRUE)", tbl)
  }
  brass_execute(ddl, pool = pool)
  invisible(TRUE)
}

as_scalar <- function(x, na) if (is.null(x) || !length(x)) na else x[[1]]

as_text <- function(x) {
  if (is.null(x)) return(NA_character_)
  if (is.list(x)) return(paste(names(x), vapply(x, function(v) paste(format(v), collapse = ","), ""),
                               sep = "=", collapse = "; "))
  paste(as.character(x), collapse = ", ")
}
