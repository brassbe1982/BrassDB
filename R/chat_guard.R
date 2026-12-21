#' Check a generated SQL statement before it runs
#'
#' The assistant ([brass_chat()]) runs SQL written by a language model. Before
#' any of it reaches the database, `brass_chat_check_sql()` refuses what a
#' question never needs: more than one statement, anything but `SELECT` /
#' `WITH` / `VALUES`, data-changing words anywhere in the statement (also
#' inside a `WITH`), `SELECT ... INTO`, row locks, functions that read files,
#' change settings, sleep, signal other sessions or run text as SQL, the
#' system catalogues, and every table or view that is not on the list the
#' assistant was given. Text inside string literals and comments is ignored
#' when looking for these words; quoted identifiers are not.
#'
#' The check is the first of three locks. The statement then runs in a
#' read-only transaction (PostgreSQL) or with `PRAGMA query_only` (SQLite),
#' and on PostgreSQL under a role that can only `SELECT` the allowed tables
#' (see [brass_chat_setup()]).
#'
#' @param sql The statement.
#' @param allowed Names of the tables and views the statement may read.
#' @param hidden Names of other tables and views in the database. A statement
#'   that names any of them is refused. Tables whose name starts with
#'   `brass_` are always refused.
#' @param engine `"postgres"`, `"sqlite"` or `"duckdb"`: adds the engine's own
#'   dangerous functions and catalogues.
#' @param schemas Names of the schemas and databases of the connection (for
#'   example from `pg_namespace`). A table named with any of them in front
#'   (`schema.table`) is refused, so the assistant always reads the filtered
#'   tables it was given. The engine's own (`main`, `temp`, `public`, ...)
#'   are always included.
#' @return The statement with its comments removed and without a trailing
#'   semicolon, invisibly: run this text, not the original, so the database
#'   reads exactly what was checked. A refusal is
#'   an error of class `brassdb_chat_refused` whose message says why, in words
#'   that can be shown to the model so it can correct itself.
#' @export
#' @examples
#' brass_chat_check_sql("SELECT COUNT(*) FROM visits", allowed = "visits")
#' try(brass_chat_check_sql("DELETE FROM visits", allowed = "visits"))
#' try(brass_chat_check_sql("SELECT * FROM users", allowed = "visits", hidden = "users"))
brass_chat_check_sql <- function(sql, allowed = character(), hidden = character(),
                                 engine = c("postgres", "sqlite", "duckdb"), schemas = character()) {
  engine <- match.arg(engine)
  if (!is.character(sql) || length(sql) != 1L || is.na(sql) || !nzchar(trimws(sql)))
    chat_refuse("The query is empty.")
  if (nchar(sql) > 20000L) chat_refuse("The query is longer than 20,000 characters.")
  lex <- chat_lex(sql, nest = engine != "sqlite")
  if (lex$dollar) chat_refuse("Dollar-quoted text is not accepted. Use ordinary 'single-quoted' strings.")
  if (lex$unicode_escape) chat_refuse("Unicode-escaped identifiers or strings (U&) are not accepted.")
  if (lex$escape_string) chat_refuse("Escape strings (E'...') are not accepted. Use ordinary 'single-quoted' strings.")
  code <- lex$code
  # one statement: a semicolon may only end the text
  body <- sub(";[[:space:]]*$", "", code)
  if (grepl(";", body, fixed = TRUE)) chat_refuse("Only one statement is accepted. Remove the extra semicolons.")
  words <- chat_words(body)
  if (!length(words)) chat_refuse("The query has no SQL keyword.")
  first <- words[[1]]
  if (!first %in% c("select", "with", "values", "(")) {
    chat_refuse(sprintf("Only read-only queries are accepted (SELECT or WITH); this one starts with %s.", toupper(first)))
  }
  bad <- intersect(words, chat_denied_words)
  if (length(bad)) {
    chat_refuse(sprintf("The query uses %s, which is not accepted: questions are answered with read-only SELECT queries.",
                        paste(toupper(bad), collapse = ", ")))
  }
  if (grepl("\\bfor\\s+(no\\s+key\\s+|key\\s+)?(update|share)\\b", tolower(body)))
    chat_refuse("Row locks (FOR UPDATE / FOR SHARE) are not accepted.")
  # schema.table would reach past the filtered views the assistant is given
  schemas <- unique(tolower(c(schemas, chat_engine_schemas(engine))))
  schemas <- schemas[nzchar(schemas) & !schemas %in% tolower(allowed)]
  qualified <- unique(unlist(regmatches(tolower(body), gregexpr("[a-z0-9_$]+(?=\\s*\\.)", tolower(body), perl = TRUE))))
  qualified <- qualified[!grepl("^[0-9]", qualified)]
  bad_schema <- intersect(qualified, schemas)
  if (length(bad_schema))
    chat_refuse(sprintf("Name tables without a schema or database in front (%s.): use the table names as given.", bad_schema[1]))
  if (engine == "duckdb") {
    # DuckDB reads a file named as text, or as a quoted name, in place of a table
    path_like <- function(x) grepl("parquet|brass_extracts|://|^\\s*[/\\\\~.]|^[a-z]:[/\\\\]", x, ignore.case = TRUE)
    if (any(grepl("[/\\\\.:*?]", lex$quoted)) || any(path_like(lex$literals)) ||
        grepl("\\b(from|join)[([:space:]]*''", tolower(body)))
      chat_refuse("Files cannot be read: name only the tables you were given, and write no path or file name in quotes.")
  }
  fun <- chat_denied_functions(engine)
  badf <- unique(words[words %in% fun$exact | grepl(fun$pattern, words)])
  if (length(badf)) {
    chat_refuse(sprintf("The query uses %s, which is not available to the assistant.", paste(badf, collapse = ", ")))
  }
  hidden <- unique(c(tolower(hidden), "sqlite_master", "sqlite_schema", "sqlite_temp_master", "sqlite_sequence",
                     "information_schema", "pg_catalog"))
  allowed <- tolower(allowed)
  hit <- unique(words[(words %in% setdiff(hidden, allowed)) | (grepl("^brass_", words) & !words %in% allowed)])
  if (length(hit)) {
    chat_refuse(sprintf("The table %s is not available. Available tables: %s.",
                        paste(hit, collapse = ", "),
                        if (length(allowed)) paste(allowed, collapse = ", ") else "none"))
  }
  invisible(trimws(sub(";[[:space:]]*$", "", lex$clean)))
}

# Schemas and databases every connection of the engine has.
chat_engine_schemas <- function(engine)
  switch(engine,
         postgres = c("public", "pg_catalog", "information_schema", "pg_toast"),
         sqlite = c("main", "temp"),
         duckdb = c("main", "temp", "system", "memory", "brass_ask", "information_schema", "pg_catalog"))

chat_refuse <- function(message) brass_abort(message, class = c("brassdb_chat_refused", "brassdb_chat"))

# Words that never appear in a read-only question
# (words that are common column names, such as "comment" or "owner", are left out:
# they cannot change anything inside a single SELECT)
chat_denied_words <- c(
  "insert", "update", "delete", "merge", "upsert", "truncate", "create", "drop", "alter",
  "grant", "revoke", "copy", "attach", "detach", "pragma", "vacuum", "analyze", "analyse", "reindex",
  "do", "execute", "prepare", "deallocate", "listen", "notify", "unlisten",
  "lock", "set", "begin", "commit", "rollback", "savepoint", "install", "checkpoint",
  "into", "discard", "nowait", "returning")

chat_denied_functions <- function(engine) {
  common <- c("set_config", "current_setting", "load_extension", "readfile", "writefile", "edit", "fts3_tokenizer",
              "getenv", "query_to_xml", "query_to_xml_and_xmlschema", "query_to_xmlschema", "table_to_xml",
              "table_to_xml_and_xmlschema", "cursor_to_xml", "database_to_xml", "schema_to_xml",
              "database_to_xml_and_xmlschema", "schema_to_xml_and_xmlschema", "lo_import", "lo_export",
              "lo_get", "lo_put", "lo_open", "lo_from_bytea", "lo_unlink", "txid_current", "nextval", "setval",
              "glob", "sniff_csv", "inet_server_addr", "inet_client_addr")
  pattern <- "^(pg_|dblink|read_|parquet_|duckdb_|sqlite_|pragma_|iceberg_|delta_scan|json_execute|query$|query_table|http|s3|postgres_|mysql_|odbc_|st_read)"
  list(exact = common, pattern = pattern)
}

# Read the statement the way the engines do. Returns
# * `code`: comments and string literals blanked, quoted identifiers unquoted
#   (non-alphanumerics as `_`), for the word checks;
# * `clean`: the statement with its comments removed and everything else
#   verbatim: this, not the original, is what runs, so an engine that reads
#   comments differently (SQLite does not nest them, PostgreSQL does) never
#   sees text the checks did not;
# * `literals` and `quoted`: the text of each string literal and quoted name.
chat_lex <- function(sql, nest = TRUE) {
  chars <- strsplit(sql, "", fixed = TRUE)[[1]]
  n <- length(chars)
  out <- character(n)
  keep <- character(n)                                   # `clean`, char by char
  literals <- character()
  quoted <- character()
  i <- 1L
  dollar <- FALSE
  unicode <- FALSE
  escape_string <- FALSE
  while (i <= n) {
    ch <- chars[i]
    nx <- if (i < n) chars[i + 1L] else ""
    if (ch == "-" && nx == "-") {                         # line comment
      while (i <= n && chars[i] != "\n") i <- i + 1L
      out[i - 1L] <- " "; keep[i - 1L] <- " "
      next
    }
    if (ch == "/" && nx == "*") {                         # block comment (nests in PostgreSQL and DuckDB, not SQLite)
      depth <- 1L
      i <- i + 2L
      while (i <= n && depth > 0L) {
        if (nest && chars[i] == "/" && i < n && chars[i + 1L] == "*") { depth <- depth + 1L; i <- i + 2L; next }
        if (chars[i] == "*" && i < n && chars[i + 1L] == "/") { depth <- depth - 1L; i <- i + 2L; next }
        i <- i + 1L
      }
      out[i - 1L] <- " "; keep[i - 1L] <- " "
      next
    }
    if ((ch == "U" || ch == "u") && nx == "&") unicode <- TRUE
    if (ch == "$") {
      # $1 placeholders are fine; $$ or $tag$ start dollar quoting
      j <- i + 1L
      while (j <= n && grepl("[A-Za-z0-9_]", chars[j])) j <- j + 1L
      if (j <= n && chars[j] == "$" && !grepl("^[0-9]+$", paste(chars[(i + 1L):max(i + 1L, j - 1L)], collapse = ""))) dollar <- TRUE
      if (j <= n && chars[j] == "$" && j == i + 1L) dollar <- TRUE
    }
    if (ch == "'") {                                      # string literal ('' escapes)
      # E'...' reads backslash escapes: its end is not where '' rules put it
      if (i > 1L && chars[i - 1L] %in% c("E", "e") && (i == 2L || !grepl("[A-Za-z0-9_$]", chars[i - 2L]))) escape_string <- TRUE
      s0 <- i
      i <- i + 1L
      while (i <= n) {
        if (chars[i] == "'") {
          if (i < n && chars[i + 1L] == "'") { i <- i + 2L; next }
          break
        }
        i <- i + 1L
      }
      e <- min(i, n)
      literals <- c(literals, gsub("''", "'", paste(chars[seq.int(s0 + 1L, length.out = max(0L, e - s0 - 1L))], collapse = ""), fixed = TRUE))
      keep[s0:e] <- chars[s0:e]
      out[i] <- " '' "
      i <- i + 1L
      next
    }
    if (ch == '"' || ch == "`" || ch == "[") {            # quoted identifier: keep its text
      close <- switch(ch, '"' = '"', "`" = "`", "[" = "]")
      j <- i + 1L
      buf <- character()
      while (j <= n) {
        if (chars[j] == close) {
          if (close == '"' && j < n && chars[j + 1L] == '"') { buf <- c(buf, '"'); j <- j + 2L; next }
          break
        }
        buf <- c(buf, chars[j])
        j <- j + 1L
      }
      quoted <- c(quoted, paste(buf, collapse = ""))
      keep[i:min(j, n)] <- chars[i:min(j, n)]
      out[i] <- paste0(" ", gsub("[^A-Za-z0-9_]", "_", paste(buf, collapse = "")), " ")
      i <- j + 1L
      next
    }
    out[i] <- ch
    keep[i] <- ch
    i <- i + 1L
  }
  list(code = paste(out, collapse = ""), clean = trimws(paste(keep, collapse = "")), literals = literals, quoted = quoted,
       dollar = dollar, unicode_escape = unicode, escape_string = escape_string)
}

chat_words <- function(code) {
  code <- tolower(code)
  # keep an opening parenthesis as a word so "(SELECT ...)" is accepted as a start
  code <- gsub("\\(", " ( ", code)
  w <- regmatches(code, gregexpr("\\(|[a-z_][a-z0-9_$]*", code))[[1]]
  w
}
