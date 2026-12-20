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
#' @return The statement without a trailing semicolon, invisibly. A refusal is
#'   an error of class `brassdb_chat_refused` whose message says why, in words
#'   that can be shown to the model so it can correct itself.
#' @export
#' @examples
#' brass_chat_check_sql("SELECT COUNT(*) FROM visits", allowed = "visits")
#' try(brass_chat_check_sql("DELETE FROM visits", allowed = "visits"))
#' try(brass_chat_check_sql("SELECT * FROM users", allowed = "visits", hidden = "users"))
brass_chat_check_sql <- function(sql, allowed = character(), hidden = character(),
                                 engine = c("postgres", "sqlite", "duckdb")) {
  engine <- match.arg(engine)
  if (!is.character(sql) || length(sql) != 1L || is.na(sql) || !nzchar(trimws(sql)))
    chat_refuse("The query is empty.")
  if (nchar(sql) > 20000L) chat_refuse("The query is longer than 20,000 characters.")
  lex <- chat_lex(sql)
  if (lex$dollar) chat_refuse("Dollar-quoted text is not accepted. Use ordinary 'single-quoted' strings.")
  if (lex$unicode_escape) chat_refuse("Unicode-escaped identifiers or strings (U&) are not accepted.")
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
  if (engine == "sqlite" && grepl("\\b(main|temp)\\s*\\.", tolower(body)))
    chat_refuse("Name tables without a schema (no main. or temp.).")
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
  invisible(trimws(sub(";[[:space:]]*$", "", sql)))
}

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
  pattern <- "^(pg_|dblink|read_|parquet_|duckdb_|sqlite_|iceberg_|delta_scan|json_execute|query$|query_table|http|s3)"
  list(exact = common, pattern = pattern)
}

# Strip string literals and comments; keep quoted identifiers (unquoted, lower-cased).
chat_lex <- function(sql) {
  chars <- strsplit(sql, "", fixed = TRUE)[[1]]
  n <- length(chars)
  out <- character(n)
  i <- 1L
  dollar <- FALSE
  unicode <- FALSE
  while (i <= n) {
    ch <- chars[i]
    nx <- if (i < n) chars[i + 1L] else ""
    if (ch == "-" && nx == "-") {                         # line comment
      while (i <= n && chars[i] != "\n") i <- i + 1L
      out[i - 1L] <- " "
      next
    }
    if (ch == "/" && nx == "*") {                         # block comment (nests in PostgreSQL)
      depth <- 1L
      i <- i + 2L
      while (i <= n && depth > 0L) {
        if (chars[i] == "/" && i < n && chars[i + 1L] == "*") { depth <- depth + 1L; i <- i + 2L; next }
        if (chars[i] == "*" && i < n && chars[i + 1L] == "/") { depth <- depth - 1L; i <- i + 2L; next }
        i <- i + 1L
      }
      out[i - 1L] <- " "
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
      i <- i + 1L
      while (i <= n) {
        if (chars[i] == "'") {
          if (i < n && chars[i + 1L] == "'") { i <- i + 2L; next }
          break
        }
        i <- i + 1L
      }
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
      out[i] <- paste0(" ", gsub("[^A-Za-z0-9_]", "_", paste(buf, collapse = "")), " ")
      i <- j + 1L
      next
    }
    out[i] <- ch
    i <- i + 1L
  }
  list(code = paste(out, collapse = ""), dollar = dollar, unicode_escape = unicode)
}

chat_words <- function(code) {
  code <- tolower(code)
  # keep an opening parenthesis as a word so "(SELECT ...)" is accepted as a start
  code <- gsub("\\(", " ( ", code)
  w <- regmatches(code, gregexpr("\\(|[a-z_][a-z0-9_$]*", code))[[1]]
  w
}
