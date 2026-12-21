# Classed conditions. Every error BrassDB raises inherits from "brassdb_error",
# so callers can catch BrassDB failures without matching message text.
#
#   brassdb_busy           SQLite SQLITE_BUSY / SQLITE_LOCKED            retryable
#   brassdb_deadlock       PostgreSQL 40P01                              retryable
#   brassdb_serialization  PostgreSQL 40001                              retryable
#   brassdb_timeout        PostgreSQL 57014 (statement timeout), 55P03 (lock timeout)
#   brassdb_constraint     unique, foreign key, not null, check violations
#   brassdb_connection     the engine could not be reached
#   brassdb_pool_exhausted no connection free within checkout_timeout
#   brassdb_config         invalid configuration
#   brassdb_no_pool        no pool registered under that name
#   brassdb_sql            any other engine error

brass_abort <- function(message, class = character(), parent = NULL, ..., call = NULL) {
  cnd <- structure(
    class = c(class, "brassdb_error", "error", "condition"),
    list(message = message, call = call, parent = parent, ...)
  )
  stop(cnd)
}

#' @export
conditionMessage.brassdb_error <- function(c) {
  msg <- c$message
  if (!is.null(c$parent)) msg <- paste0(msg, "\nCaused by: ", conditionMessage(c$parent))
  msg
}

retryable_classes <- c("brassdb_busy", "brassdb_deadlock", "brassdb_serialization")

# Map an engine error to a BrassDB class
classify_error <- function(e, engine) {
  if (inherits(e, "brassdb_error")) return(class(e)[1])
  msg <- conditionMessage(e)
  state <- e$sqlstate
  if (is.null(state)) {
    m <- regmatches(msg, regexpr("SQLSTATE: [0-9A-Z]{5}", msg))
    state <- if (length(m)) sub("SQLSTATE: ", "", m) else NA_character_
  }
  if (!is.na(state)) {
    if (state == "40P01") return("brassdb_deadlock")
    if (state == "40001") return("brassdb_serialization")
    if (state %in% c("57014", "55P03")) return("brassdb_timeout")
    if (substr(state, 1, 2) == "23") return("brassdb_constraint")
    if (substr(state, 1, 2) == "08") return("brassdb_connection")
    # 57P01-57P03: the server is shutting down, crashed, or not yet accepting
    if (state %in% c("57P01", "57P02", "57P03")) return("brassdb_connection")
    return("brassdb_sql")
  }
  if (grepl("database is locked|database is busy|database table is locked|SQLITE_BUSY|SQLITE_LOCKED",
            msg, ignore.case = TRUE)) return("brassdb_busy")
  if (grepl("UNIQUE constraint|FOREIGN KEY constraint|NOT NULL constraint|CHECK constraint",
            msg, ignore.case = TRUE)) return("brassdb_constraint")
  if (grepl("unable to open database|could not connect|connection to server|server closed the connection|no connection to the server|terminating connection|connection is closed|connection has been closed|lost synchronization with server|SSL SYSCALL error|could not receive data|could not send data",
            msg, ignore.case = TRUE))
    return("brassdb_connection")
  "brassdb_sql"
}

# Re-raise an engine error as a classed BrassDB condition and count it
rethrow_classified <- function(e, ctx, what) {
  if (inherits(e, "brassdb_error")) stop(e)
  cls <- classify_error(e, ctx$engine)
  metrics_error(ctx$name, cls)
  brass_abort(sprintf("BrassDB %s failed on pool '%s' (%s).", what, ctx$name, cls),
              class = cls, parent = e, sqlstate = e$sqlstate)
}
