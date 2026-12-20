#' Draft a data dictionary for the assistant from the database
#'
#' The model writes better SQL when it knows what each table and column
#' means. `brass_chat_dictionary()` drafts the dictionary 'querychat' reads
#' (the data-dict YAML format) from what the database already knows: column
#' types, primary keys, foreign keys (written as relationships, so the model
#' knows how to join), and on PostgreSQL the comments set with
#' `COMMENT ON`. It reads no row. Review the draft, write a description for
#' each table and the important columns, list the values of coded columns
#' (`values:`) and fill the glossary with the clinic's own words, then pass
#' the file to [brass_chat()] as `data_dict`.
#'
#' With `privacy = TRUE`, the values listed in the dictionary are the only
#' values the model ever sees, so list the codes it needs (statuses, service
#' names) there.
#'
#' @param tables Tables to describe.
#' @param file Where to write the YAML. `NULL` returns the list only.
#' @param glossary Named character vector of terms and their meaning.
#' @param pool Pool name.
#' @return The dictionary as a list, invisibly when written to `file`.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_execute("CREATE TABLE doctors (id INTEGER PRIMARY KEY, name TEXT)")
#' brass_execute("CREATE TABLE visits (id INTEGER PRIMARY KEY,
#'   doctor_id INTEGER REFERENCES doctors(id), day TEXT, fee REAL)")
#' str(brass_chat_dictionary(c("visits", "doctors"))$relationships)
#' brass_close()
brass_chat_dictionary <- function(tables, file = NULL, glossary = NULL, pool = "default") {
  ctx <- get_ctx(pool)
  info <- with_connection(ctx, function(con) lapply(tables, function(t) chat_table_info(ctx, con, t)))
  names(info) <- tables
  tabs <- lapply(info, function(i) {
    cols <- lapply(seq_len(nrow(i$columns)), function(k) {
      c0 <- i$columns[k, ]
      out <- list(name = c0$name, type = chat_dict_type(c0$type, c0$name, c0$pk, c0$fk))
      cons <- c(if (isTRUE(c0$pk)) "primary_key", if (isTRUE(c0$fk)) "foreign_key")
      if (length(cons)) out$constraints <- as.list(cons)
      if (!is.na(c0$comment) && nzchar(c0$comment)) out$description <- c0$comment
      out
    })
    list(description = if (!is.na(i$comment) && nzchar(i$comment)) i$comment else "TODO: one sentence on what one row of this table is.",
         columns = cols)
  })
  rel <- list()
  for (t in tables) {
    fk <- info[[t]]$fks
    for (k in seq_len(nrow(fk))) {
      if (!fk$to_table[k] %in% tables) next
      rel[[length(rel) + 1L]] <- list(
        description = sprintf("Each %s row refers to one %s row.", t, fk$to_table[k]),
        cardinality = "many-to-one",
        join = sprintf("%s.%s = %s.%s", t, fk$from[k], fk$to_table[k], fk$to[k]))
    }
  }
  dict <- list(version = "0.2.0", tables = tabs)
  if (length(rel)) dict$relationships <- rel
  dict$glossary <- if (length(glossary)) as.list(glossary) else list(TODO = "Words the clinic uses in questions, and what they mean in these tables.")
  if (!is.null(file)) {
    if (!requireNamespace("yaml", quietly = TRUE)) brass_abort("Writing a data dictionary needs the yaml package.", class = "brassdb_config")
    yaml::write_yaml(dict, file)
    return(invisible(dict))
  }
  dict
}

#' A greeting for the assistant, without calling the model
#'
#' When the assistant opens, it greets the user with a few example
#' questions they can click. 'querychat' writes the greeting with the model
#' each time a user arrives unless it is given one, which costs a model call
#' per visit and gives a different text each time. `brass_chat_greeting()`
#' returns a greeting instead: the stored file when there is one; otherwise
#' text written from the table names, in French or English, which
#' [brass_chat()] uses by default. With `generate = TRUE` and a `qc` object,
#' the model drafts one (from the table structure only) and it is saved to
#' `file` to review and keep.
#'
#' Wrap a suggestion in `<span class="suggestion">...</span>`: clicking it
#' puts the text in the chat box.
#'
#' @param tables Table names.
#' @param file A stored greeting (Markdown). Read when it exists; written
#'   when `generate = TRUE`.
#' @param language `"fr"` or `"en"`.
#' @param privacy `TRUE` suggests filters only (what the assistant can do
#'   with privacy on).
#' @param generate Ask the model for a greeting (needs `qc`).
#' @param qc A [brass_chat()] object, for `generate = TRUE`.
#' @return The greeting (Markdown text).
#' @export
#' @examples
#' cat(brass_chat_greeting(c("visits", "invoices"), language = "fr"))
brass_chat_greeting <- function(tables, file = NULL, language = c("en", "fr"), privacy = TRUE, generate = FALSE, qc = NULL) {
  language <- match.arg(language)
  if (!is.null(file) && file.exists(file) && !isTRUE(generate))
    return(paste(readLines(file, warn = FALSE, encoding = "UTF-8"), collapse = "\n"))
  if (isTRUE(generate)) {
    if (is.null(qc)) brass_abort("`generate = TRUE` needs `qc`, the brass_chat() object.", class = "brassdb_config")
    txt <- qc$generate_greeting(echo = "none")
    txt <- paste(as.character(txt), collapse = "\n")
    if (!is.null(file)) writeLines(enc2utf8(txt), file, useBytes = TRUE)
    return(txt)
  }
  s <- function(x) sprintf("* <span class=\"suggestion\">%s</span>", x)
  t1 <- tables[[1]]
  if (language == "fr") {
    txt <- c(
      "Bonjour ! Posez une question sur les donn\u00e9es en langage courant ; je la traduis en requ\u00eate SQL et le r\u00e9sultat s'affiche \u00e0 l'\u00e9cran.",
      "",
      sprintf("Tables disponibles : %s.", paste(tables, collapse = ", ")),
      "",
      "##### Filtrer et trier",
      s(sprintf("Montre les 50 derni\u00e8res lignes de %s", t1)),
      s(sprintf("Trie %s du plus r\u00e9cent au plus ancien", t1)),
      if (!isTRUE(privacy)) c("", "##### Questions", s(sprintf("Combien de lignes compte %s par mois ?", t1))),
      "",
      if (isTRUE(privacy)) "Je ne vois jamais les lignes elles-m\u00eames : seulement la structure des tables. La requ\u00eate utilis\u00e9e reste visible.")
  } else {
    txt <- c(
      "Hello! Ask a question about the data in plain words; I turn it into an SQL query and the result appears on screen.",
      "",
      sprintf("Tables available: %s.", paste(tables, collapse = ", ")),
      "",
      "##### Filter and sort",
      s(sprintf("Show the 50 most recent rows of %s", t1)),
      s(sprintf("Sort %s from newest to oldest", t1)),
      if (!isTRUE(privacy)) c("", "##### Questions", s(sprintf("How many rows does %s have per month?", t1))),
      "",
      if (isTRUE(privacy)) "I never see the rows themselves, only the structure of the tables. The query I used stays visible.")
  }
  txt <- paste(txt, collapse = "\n")
  if (!is.null(file)) writeLines(enc2utf8(txt), file, useBytes = TRUE)
  txt
}

chat_table_info <- function(ctx, con, t) {
  if (ctx$engine == "postgres") {
    cols <- DBI::dbGetQuery(con, "
      SELECT a.attname AS name, format_type(a.atttypid, a.atttypmod) AS type,
             col_description(a.attrelid, a.attnum) AS comment,
             EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conrelid = a.attrelid AND k.contype = 'p' AND a.attnum = ANY (k.conkey)) AS pk,
             EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conrelid = a.attrelid AND k.contype = 'f' AND a.attnum = ANY (k.conkey)) AS fk
      FROM pg_attribute a
      WHERE a.attrelid = to_regclass($1) AND a.attnum > 0 AND NOT a.attisdropped
      ORDER BY a.attnum", params = list(dq(t)))
    if (!nrow(cols)) brass_abort(paste("No such table:", t), class = "brassdb_config")
    comment <- DBI::dbGetQuery(con, "SELECT obj_description(to_regclass($1), 'pg_class') AS c", params = list(dq(t)))$c
    fks <- DBI::dbGetQuery(con, "
      SELECT af.attname AS \"from\", ct.relname AS to_table, at.attname AS \"to\"
      FROM pg_constraint k
      JOIN LATERAL unnest(k.conkey, k.confkey) AS u(fk, tk) ON true
      JOIN pg_attribute af ON af.attrelid = k.conrelid AND af.attnum = u.fk
      JOIN pg_attribute at ON at.attrelid = k.confrelid AND at.attnum = u.tk
      JOIN pg_class ct ON ct.oid = k.confrelid
      WHERE k.conrelid = to_regclass($1) AND k.contype = 'f'", params = list(dq(t)))
  } else {
    ti <- DBI::dbGetQuery(con, sprintf("PRAGMA table_info(%s)", dq(t)))
    if (!nrow(ti)) brass_abort(paste("No such table:", t), class = "brassdb_config")
    fk0 <- DBI::dbGetQuery(con, sprintf("PRAGMA foreign_key_list(%s)", dq(t)))
    fks <- data.frame(from = fk0$from %||% character(), to_table = fk0$table %||% character(),
                      to = fk0$to %||% character(), stringsAsFactors = FALSE)
    if (nrow(fks)) fks$to[is.na(fks$to)] <- "id"
    cols <- data.frame(name = ti$name, type = ti$type, comment = NA_character_, pk = ti$pk > 0,
                       fk = ti$name %in% fks$from, stringsAsFactors = FALSE)
    comment <- NA_character_
  }
  list(columns = cols, comment = if (length(comment)) comment else NA_character_, fks = fks)
}

# data-dict semantic types: string, number, number(id), number(quantity), date, enum
chat_dict_type <- function(type, name, pk, fk) {
  type <- tolower(type)
  if (isTRUE(pk) || isTRUE(fk) || grepl("(^id$|_id$)", name)) return("number(id)")
  if (grepl("date|time", type)) return("date")
  if (grepl("int|real|double|numeric|decimal|float|money|serial", type)) return("number")
  if (grepl("bool", type)) return("enum")
  if (grepl("(^|_)(date|day|at|on)$", name)) return("date")
  "string"
}
