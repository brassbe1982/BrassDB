#' Copy a SQLite database to PostgreSQL
#'
#' Creates the translated schema on `to`, copies every table from `from`
#' converting values to their new types, resets identity sequences, adds the
#' indexes and foreign keys, then compares every table: row counts and a
#' checksum of the values on both sides. Nothing is written to `from`.
#'
#' Values that cannot be converted stop the copy of that table with
#' `brassdb_copy`, naming the column and an example, so no value is silently
#' lost. Empty strings in date and time columns become `NULL`, as the
#' translation notes say.
#'
#' @param from Pool name of the SQLite source.
#' @param to Pool name of the PostgreSQL target. Its tables are created.
#' @param schema A [brass_translate_schema()] result, or `NULL` to translate now.
#' @param tables Tables to copy, or `NULL` for all in `schema`.
#' @param create If `FALSE`, the tables must already exist on `to`.
#' @param validate_foreign_keys Validate each foreign key after the copy.
#'   Violations are reported, and that key stays `NOT VALID`.
#' @return A data frame with one row per table: row counts, checksums,
#'   `match`, and any foreign keys that failed validation.
#' @export
#' @examplesIf nzchar(Sys.getenv("BRASSDB_PG_HOST"))
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")), name = "from")
#' brass_execute("CREATE TABLE brassdb_example (id INTEGER PRIMARY KEY, v TEXT)", pool = "from")
#' brass_execute("INSERT INTO brassdb_example (v) VALUES ('a')", pool = "from")
#' # host, user and password come from the BRASSDB_PG_* variables
#' brass_pool(brass_config("postgres"), name = "to")
#' brass_copy_database("from", "to")
#' brass_execute("DROP TABLE brassdb_example", pool = "to")
#' brass_close("from")
#' brass_close("to")
brass_copy_database <- function(from, to, schema = NULL, tables = NULL, create = TRUE,
                                validate_foreign_keys = TRUE) {
  src <- get_ctx(from); dst <- get_ctx(to)
  if (src$engine != "sqlite" || dst$engine != "postgres")
    brass_abort("brass_copy_database() copies a SQLite pool to a PostgreSQL pool.", class = "brassdb_config")
  if (is.null(schema)) schema <- brass_translate_schema(from)
  cols <- schema$columns
  tables <- if (is.null(tables)) unique(cols$table) else tables
  if (create) {
    pick <- vapply(schema$create, function(s) {
      tn <- sub("^CREATE TABLE IF NOT EXISTS \"?([^ \"(]+)\"? \\(.*$", "\\1", strsplit(s, "\n")[[1]][1])
      tn %in% tolower(tables)
    }, logical(1))
    brass_transaction(function() for (s in schema$create[pick]) brass_execute(s, pool = to), pool = to)
  }

  results <- list()
  for (t in tables) {
    tc <- cols[cols$table == t, ]
    df <- read_sqlite_as_text(from, t, tc)
    conv <- convert_for_target(df, tc, t)
    names(conv) <- tc$target_column[match(names(conv), tc$column)]
    brass_transaction(function(con) {
      if (nrow(conv)) DBI::dbAppendTable(con, DBI::dbQuoteIdentifier(con, tolower(t)), conv)
      id_cols <- tc$target_column[tc$reason == "integer primary key -> identity"]
      for (idc in id_cols) {
        brass_query(sprintf("SELECT setval(pg_get_serial_sequence('%s', '%s'), COALESCE((SELECT MAX(%s) FROM %s), 0) + 1, false)",
                            pg_ident(tolower(t)), idc, pg_ident(idc), pg_ident(tolower(t))), pool = to)
      }
    }, pool = to)
    results[[t]] <- data.frame(table = t, source_rows = nrow(df), stringsAsFactors = FALSE)
  }

  fk_failed <- character()
  for (s in schema$post) {
    tn <- tolower(sub("^ALTER TABLE \"?([^ \"]+)\"? .*$", "\\1", s))
    tn <- if (grepl("^ALTER", s)) tn else tolower(sub("^.* ON \"?([^ \"(]+)\"? \\(.*$", "\\1", s))
    if (!tn %in% tolower(tables)) next
    if (grepl("FOREIGN KEY .* REFERENCES \"?([^ \"]+)", s)) {
      ref <- tolower(sub("^.* REFERENCES \"?([^ \"(]+)\"? \\(.*$", "\\1", s))
      if (!ref %in% tolower(tables)) next
    }
    brass_execute(s, pool = to)
    if (validate_foreign_keys && grepl("ADD CONSTRAINT", s)) {
      cn <- sub("^.* ADD CONSTRAINT (\"?[^ ]+\"?) FOREIGN KEY.*$", "\\1", s)
      ok <- tryCatch({ brass_execute(sprintf("ALTER TABLE %s VALIDATE CONSTRAINT %s", pg_ident(tn), cn), pool = to); TRUE },
                     brassdb_error = function(e) FALSE)
      if (!ok) fk_failed <- c(fk_failed, paste0(tn, ":", gsub('"', "", cn)))
    }
  }

  out <- do.call(rbind, results)
  sums <- lapply(tables, function(t) {
    tc <- cols[cols$table == t, ]
    c(source = brass_table_checksum(t, pool = from, columns = tc),
      target = brass_table_checksum(tolower(t), pool = to, columns = tc))
  })
  out$target_rows <- vapply(tables, function(t) as.integer(brass_query(sprintf("SELECT COUNT(*) AS n FROM %s", pg_ident(tolower(t))), pool = to)$n), 1L)
  out$source_checksum <- vapply(sums, `[[`, "", "source")
  out$target_checksum <- vapply(sums, `[[`, "", "target")
  out$match <- out$source_rows == out$target_rows & out$source_checksum == out$target_checksum
  out$fk_not_valid <- vapply(tolower(out$table), function(t) paste(sub("^[^:]+:", "", fk_failed[startsWith(fk_failed, paste0(t, ":"))]), collapse = ";"), "")
  rownames(out) <- NULL
  out
}

# SQLite columns can mix storage types; reading each as text (BLOBs as they
# are) means no value is coerced to NA on the way out.
read_sqlite_as_text <- function(pool, table, tc) {
  brass_with_connection(function(con) {
    sel <- vapply(seq_len(nrow(tc)), function(j) {
      q <- DBI::dbQuoteIdentifier(con, tc$column[j])
      if (tc$target_type[j] == "BYTEA") q else sprintf("CAST(%s AS TEXT) AS %s", q, q)
    }, "")
    DBI::dbGetQuery(con, sprintf("SELECT %s FROM %s", paste(sel, collapse = ", "), DBI::dbQuoteIdentifier(con, table)))
  }, pool = pool)
}

convert_for_target <- function(df, tc, table) {
  for (j in seq_len(nrow(tc))) {
    col <- tc$column[j]; type <- tc$target_type[j]
    x <- df[[col]]
    if (is.null(x)) next
    was <- !is.na(x)
    y <- switch(type,
      "BOOLEAN" = as.logical(as.integer(as.numeric(x))),
      "TIMESTAMPTZ" = parse_datetime_text(x),
      "DATE" = parse_date_text(x),
      "NUMERIC(18,2)" = , "DOUBLE PRECISION" = suppressWarnings(as.numeric(x)),
      "INTEGER" = , "BIGINT" = suppressWarnings(as.numeric(x)),
      "TEXT" = as.character(x),
      x)
    empty_ok <- type %in% c("TIMESTAMPTZ", "DATE") & is.character(x) & !is.na(x) & !nzchar(trimws(x))
    lost <- was & is.na(y) & !empty_ok
    if (any(lost)) brass_abort(sprintf("Copy of %s.%s stopped: %d value(s) do not convert to %s (e.g. '%s').",
                                       table, col, sum(lost), type, as.character(x[lost][1])),
                               class = "brassdb_copy")
    df[[col]] <- y
  }
  df
}

#' Checksum of a table's values
#'
#' An MD5 over every row, independent of row order and of how each engine
#' stores a value: numbers are compared to 6 decimals, flags as 0/1, times in
#' UTC to the millisecond, dates as `YYYY-MM-DD`, empty date strings as NULL.
#'
#' @param table Table name.
#' @param pool Pool name.
#' @param columns Optional column map from [brass_translate_schema()] (`columns`
#'   element rows for this table), so both engines are read with the same types.
#' @return A string: the MD5 hex digest.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_execute("CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)")
#' brass_execute("INSERT INTO t (v) VALUES ('a'), ('b')")
#' brass_table_checksum("t")
#' brass_close()
brass_table_checksum <- function(table, pool = "default", columns = NULL) {
  ctx <- get_ctx(pool)
  if (!is.null(columns) && ctx$engine == "sqlite") {
    df <- read_sqlite_as_text(ctx, table, columns)
    types <- columns$target_type
  } else if (!is.null(columns)) {
    df <- brass_with_connection(function(con) DBI::dbGetQuery(con, sprintf("SELECT * FROM %s", DBI::dbQuoteIdentifier(con, table))), pool = ctx)
    df <- df[, columns$target_column, drop = FALSE]
    types <- columns$target_type
  } else {
    df <- brass_with_connection(function(con) DBI::dbGetQuery(con, sprintf("SELECT * FROM %s", DBI::dbQuoteIdentifier(con, table))), pool = ctx)
    types <- rep(NA_character_, ncol(df))
  }
  canon <- Map(canonical_values, df, types)
  rows <- if (nrow(df)) do.call(paste, c(canon, sep = "\x1f")) else character()
  f <- tempfile(); on.exit(unlink(f))
  writeBin(charToRaw(enc2utf8(paste(sort(rows, method = "radix"), collapse = "\x1e"))), f)
  unname(tools::md5sum(f))
}

canonical_values <- function(x, type) {
  if (!is.na(type)) {
    x <- switch(type,
      "TIMESTAMPTZ" = if (inherits(x, "POSIXct")) x else parse_datetime_text(x),
      "DATE" = if (inherits(x, "Date")) x else parse_date_text(x),
      "BOOLEAN" = as.integer(as.logical(if (is.character(x)) as.integer(as.numeric(x)) else x)),
      "NUMERIC(18,2)" = , "DOUBLE PRECISION" = , "INTEGER" = , "BIGINT" = suppressWarnings(as.numeric(x)),
      x)
  }
  out <- if (inherits(x, "POSIXct")) format(x, "%Y-%m-%d %H:%M:%OS3", tz = "UTC")
  else if (inherits(x, "Date")) format(x, "%Y-%m-%d")
  else if (is.logical(x)) as.character(as.integer(x))
  else if (is.numeric(x) || inherits(x, "integer64")) {
    v <- formatC(round(as.numeric(x), 6), format = "f", digits = 6)
    sub("\\.?0+$", "", v)
  } else if (inherits(x, "blob") || is.list(x)) vapply(x, function(b) if (is.null(b)) NA_character_ else paste(as.character(b), collapse = ""), "")
  else enc2utf8(as.character(x))
  out[is.na(x)] <- "\\N"
  out
}
