#' @importClassesFrom RPostgres PqDriver PqConnection
#' @importFrom DBI dbConnect dbSendQuery
#' @importFrom methods setClass setMethod new callNextMethod
NULL

# PostgreSQL connections that accept SQL written for SQLite --------------------
#
# A pool configured with sqlite_compat = TRUE creates its connections with this
# driver. Every statement goes through brass_sqlite_sql() before RPostgres sees
# it, and the brass_compat schema (brass_install_sqlite_compat()) supplies
# SQLite's functions. This is a porting aid: it lets an app written for SQLite
# run on PostgreSQL first and be rewritten statement by statement afterwards.

methods::setClass("BrassCompatDriver", contains = "PqDriver")
methods::setClass("BrassCompatConnection", contains = "PqConnection")

compat_driver <- function() methods::new("BrassCompatDriver", RPostgres::Postgres())

#' @rdname brass_sqlite_sql
#' @param drv,conn,statement,params,... DBI method arguments.
#' @export
methods::setMethod("dbConnect", "BrassCompatDriver", function(drv, ...) {
  con <- methods::callNextMethod()
  methods::new("BrassCompatConnection", con)
})

#' @rdname brass_sqlite_sql
#' @export
methods::setMethod("dbSendQuery", c("BrassCompatConnection", "character"), function(conn, statement, params = NULL, ...) {
  sql <- brass_sqlite_sql(statement, conn)
  if (!is.null(params)) params <- compat_params(params)
  if (isTRUE(getOption("brassdb.trace_compat", FALSE)) && !identical(sql, statement))
    message("[brass_compat] ", gsub("\\s+", " ", statement), "\n   -> ", gsub("\\s+", " ", sql))
  log <- getOption("brassdb.compat_error_log")
  pq_send <- pq_send_query()
  if (is.null(log)) return(pq_send(conn, sql, params = params, ...))
  tryCatch(pq_send(conn, sql, params = params, ...), error = function(e) {
    cat(sprintf("---\n%s\nSQL: %s\nERR: %s\n", format(Sys.time()), gsub("\\s+", " ", sql),
                gsub("\\s+", " ", conditionMessage(e))), file = log, append = TRUE)
    stop(e)
  })
})

# RPostgres's own method, looked up once (callNextMethod() costs more than the query)
pq_send_query <- function() {
  if (is.null(.compat_sql_cache$.pq_send)) .compat_sql_cache$.pq_send <- methods::getMethod("dbSendQuery", "PqConnection")
  .compat_sql_cache$.pq_send
}

compat_params <- function(params) {
  params <- if (is.list(params)) params else as.list(params)
  if (!length(params)) return(NULL)
  lapply(params, function(v) {
    if (is.null(v) || !length(v)) return(NA_character_)
    if (is.factor(v)) return(as.character(v))
    if (inherits(v, "POSIXt")) return(format(v, "%Y-%m-%d %H:%M:%S"))
    if (inherits(v, "Date")) return(format(v, "%Y-%m-%d"))
    if (is.logical(v)) return(as.integer(v))
    if (inherits(v, "difftime")) return(as.numeric(v))
    v
  })
}

#' SQL written for SQLite, for PostgreSQL
#'
#' Rewrites one statement written for SQLite so PostgreSQL accepts it, as the
#' connections of a `sqlite_compat` pool do for every statement:
#'
#' * `?` placeholders become `$1`, `$2`, ...;
#' * `INSERT OR IGNORE` becomes `INSERT ... ON CONFLICT DO NOTHING`, and
#'   `INSERT OR REPLACE` / `REPLACE INTO` an upsert on the table's primary key
#'   or a unique key covered by the inserted columns;
#' * `PRAGMA table_info(t)` reads `information_schema`; other pragmas are
#'   answered without effect (`integrity_check` answers `ok`);
#' * `LIKE` becomes `ILIKE`, as SQLite's `LIKE` ignores case;
#' * aliases written as strings (`AS 'Total'`) become quoted identifiers;
#' * in `CREATE TABLE` and `ALTER TABLE ... ADD COLUMN`, SQLite types and
#'   defaults become PostgreSQL ones (`INTEGER PRIMARY KEY AUTOINCREMENT` an
#'   identity column, `DATETIME` and `DATE` text, `REAL` double precision,
#'   `BOOLEAN` integer, `CURRENT_TIMESTAMP` the same text SQLite stores).
#'
#' Date and string functions (`date()`, `datetime()`, `strftime()`,
#' `julianday()`, `ifnull()`, `group_concat()`, `last_insert_rowid()`, ...) are
#' left as they are: [brass_install_sqlite_compat()] creates them in
#' PostgreSQL.
#'
#' @param sql One SQL statement.
#' @param con Optional PostgreSQL connection, used to find the conflict key of
#'   `INSERT OR REPLACE`.
#' @return The rewritten statement.
#' @export
#' @examples
#' brass_sqlite_sql("SELECT name AS 'Nom' FROM patients WHERE name LIKE ? AND id = ?")
#' brass_sqlite_sql("INSERT OR IGNORE INTO roles (role_name) VALUES (?)")
brass_sqlite_sql <- function(sql, con = NULL) {
  if (length(sql) != 1 || is.na(sql)) return(sql)
  # apps send the same statements again and again: rewrite each text once
  hit <- .compat_sql_cache[[sql]]
  if (!is.null(hit)) return(hit)
  out <- rewrite_sqlite_sql(sql, con)
  # names are limited to 10,000 bytes; an upsert rewritten without a
  # connection has no conflict key yet
  if (nchar(sql, "bytes") > 9000L || (is.null(con) && grepl("^\\s*(INSERT\\s+OR\\s+REPLACE|REPLACE)\\b", sql, ignore.case = TRUE)))
    return(out)
  if (length(.compat_sql_cache) >= 5000L) rm(list = ls(.compat_sql_cache, all.names = TRUE), envir = .compat_sql_cache)
  assign(sql, out, envir = .compat_sql_cache)
  out
}

.compat_sql_cache <- new.env(parent = emptyenv(), hash = TRUE)

rewrite_sqlite_sql <- function(sql, con = NULL) {
  m <- mask_sql(sql)
  s <- m$code
  trimmed <- trimws(s)

  # PRAGMA
  if (grepl("^PRAGMA\\b", trimmed, ignore.case = TRUE)) return(pragma_sql(trimmed, m))

  # INSERT OR IGNORE / OR REPLACE / REPLACE INTO
  conflict <- NULL
  if (grepl("^INSERT\\s+OR\\s+IGNORE\\s+INTO\\b", trimmed, ignore.case = TRUE)) {
    s <- sub("INSERT\\s+OR\\s+IGNORE\\s+INTO", "INSERT INTO", s, ignore.case = TRUE)
    conflict <- " ON CONFLICT DO NOTHING"
  } else if (grepl("^(INSERT\\s+OR\\s+REPLACE|REPLACE)\\s+INTO\\b", trimmed, ignore.case = TRUE)) {
    s <- sub("(INSERT\\s+OR\\s+REPLACE|REPLACE)\\s+INTO", "INSERT INTO", s, ignore.case = TRUE)
    conflict <- replace_conflict_clause(s, con)
  }

  # DDL types and defaults
  is_ddl <- grepl("^(CREATE\\s+(TEMP\\s+|TEMPORARY\\s+)?TABLE|ALTER\\s+TABLE\\s+\\S+\\s+ADD)\\b", trimmed, ignore.case = TRUE)
  if (is_ddl) s <- ddl_types(s)

  # SQLite functions whose names PostgreSQL also knows (as types or with other
  # rules) are called in brass_compat explicitly
  s <- qualify_functions(s, is_ddl)
  # SQLite's CURRENT_* are UTC text, not timestamps with a time zone
  s <- gsub("(?<![.\\w])CURRENT_TIMESTAMP\\b", "to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS')", s, perl = TRUE, ignore.case = TRUE)
  s <- gsub("(?<![.\\w])CURRENT_DATE\\b", "to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD')", s, perl = TRUE, ignore.case = TRUE)
  s <- gsub("(?<![.\\w])CURRENT_TIME\\b", "to_char(now() AT TIME ZONE 'UTC', 'HH24:MI:SS')", s, perl = TRUE, ignore.case = TRUE)

  # case-insensitive LIKE, string aliases, placeholders
  s <- gsub("(?<![A-Za-z_])LIKE\\b", "ILIKE", s, perl = TRUE, ignore.case = TRUE)
  s <- gsub("(?<![A-Za-z_])IILIKE\\b", "ILIKE", s, perl = TRUE, ignore.case = TRUE)
  s <- alias_strings(s, m)
  s <- quote_mixed_aliases(s)
  s <- number_placeholders(s)
  # a parameter only tested for NULL has no type PostgreSQL can infer
  s <- gsub("(\\$\\d+)(\\s+IS\\s+(NOT\\s+)?NULL\\b)", "\\1::text\\2", s, perl = TRUE, ignore.case = TRUE)

  if (!is.null(conflict)) s <- append_clause(s, conflict)
  out <- unmask_sql(s, m)
  if (grepl("^CREATE\\s+(UNIQUE\\s+)?INDEX\\s+IF\\s+NOT\\s+EXISTS\\b", trimmed, ignore.case = TRUE))
    out <- guard_create_index(out)
  out
}

# PostgreSQL checks that the caller owns the table before it looks whether
# the index of CREATE INDEX IF NOT EXISTS already exists, so an app login that
# does not own the table fails even when there is nothing to do. Create the
# index only when its name is free.
guard_create_index <- function(sql) {
  name <- sub("(?is)^\\s*CREATE\\s+(UNIQUE\\s+)?INDEX\\s+IF\\s+NOT\\s+EXISTS\\s+(\"[^\"]+\"|[^\\s(]+).*$", "\\2", sql, perl = TRUE)
  if (identical(name, sql)) return(sql)
  if (!grepl('^"', name)) name <- tolower(name)
  name <- gsub('"', "", name, fixed = TRUE)
  sprintf("DO $brass_idx$ BEGIN IF to_regclass(%s) IS NULL THEN EXECUTE %s; END IF; END $brass_idx$",
          sql_string(paste0('"', gsub('"', '""', name, fixed = TRUE), '"')), sql_string(sql))
}

sql_string <- function(x) paste0("'", gsub("'", "''", x, fixed = TRUE), "'")

# SQLite keeps the case of an unquoted alias (AS Montant); PostgreSQL folds it
# to lower case. Quote such aliases, and the other references to them.
quote_mixed_aliases <- function(s) {
  a <- regmatches(s, gregexpr("(*UCP)(?i)\\bAS\\s+[\\p{L}_][\\p{L}\\p{N}_]*", s, perl = TRUE))[[1]]
  a <- unique(sub("(*UCP)(?i)^AS\\s+", "", a, perl = TRUE))
  # keywords and types (AS INTEGER, AS IDENTITY) are written in capitals
  a <- a[a != tolower(a) & a != toupper(a)]
  for (x in a) s <- gsub(paste0("(*UCP)(?<![.\\w\"\001])", x, "(?![\\w\"(])"), paste0("\"", x, "\""), s, perl = TRUE)
  s
}

qualify_functions <- function(s, is_ddl) {
  # not after a dot (already qualified), not after AS (a cast) and, in DDL,
  # not after a column name (a type such as TIME(3) or CHAR(10))
  guard <- if (is_ddl) "(?<![.\\w\"])(?<!\\bAS )(?<![A-Za-z0-9_\"] )" else "(?<![.\\w\"])(?<!\\bAS )"
  for (f in c("date", "datetime", "julianday", "strftime", "substr"))
    s <- gsub(paste0(guard, f, "\\s*\\("), paste0("brass_compat.", f, "("), s, perl = TRUE, ignore.case = TRUE)
  s <- gsub(paste0(guard, "time\\s*\\("), "brass_compat.\"time\"(", s, perl = TRUE, ignore.case = TRUE)
  s <- gsub(paste0(guard, "char\\s*\\("), "chr(", s, perl = TRUE, ignore.case = TRUE)
  s
}

# Mask string literals and comments with \001N\001 so rewrites only touch code.
mask_sql <- function(sql) {
  chars <- strsplit(sql, "", fixed = TRUE)[[1]]
  n <- length(chars)
  out <- character(); lits <- character()
  i <- 1L
  buf <- character()
  while (i <= n) {
    ch <- chars[i]; nxt <- if (i < n) chars[i + 1L] else ""
    if (ch == "'") {
      j <- i + 1L
      repeat {
        if (j > n) break
        if (chars[j] == "'" && j < n && chars[j + 1L] == "'") { j <- j + 2L; next }
        if (chars[j] == "'") break
        j <- j + 1L
      }
      lits <- c(lits, paste(chars[i:min(j, n)], collapse = ""))
      buf <- c(buf, "\001", as.character(length(lits)), "\001")
      i <- j + 1L
    } else if (ch == "-" && nxt == "-") {
      j <- i
      while (j <= n && chars[j] != "\n") j <- j + 1L
      i <- j      # drop the comment, keep the newline
    } else if (ch == "/" && nxt == "*") {
      j <- i + 2L
      while (j < n && !(chars[j] == "*" && chars[j + 1L] == "/")) j <- j + 1L
      buf <- c(buf, " ")
      i <- j + 2L
    } else if (ch == '"') {
      j <- i + 1L
      while (j <= n && chars[j] != '"') j <- j + 1L
      lits <- c(lits, paste(chars[i:min(j, n)], collapse = ""))
      buf <- c(buf, "\001", as.character(length(lits)), "\001")
      i <- j + 1L
    } else {
      buf <- c(buf, ch); i <- i + 1L
    }
  }
  list(code = paste(buf, collapse = ""), lits = lits)
}

unmask_sql <- function(s, m) {
  if (!length(m$lits)) return(s)
  parts <- strsplit(s, "\001", fixed = TRUE)[[1]]
  # odd positions are code, even positions are literal indexes
  idx <- seq_along(parts) %% 2 == 0
  parts[idx] <- m$lits[as.integer(parts[idx])]
  paste(parts, collapse = "")
}

lit_value <- function(lit) {
  if (startsWith(lit, "'")) gsub("''", "'", substr(lit, 2, nchar(lit) - 1), fixed = TRUE) else substr(lit, 2, nchar(lit) - 1)
}

number_placeholders <- function(s) {
  k <- 0L
  parts <- strsplit(paste0(s, " "), "?", fixed = TRUE)[[1]]
  if (length(parts) == 1L) return(s)
  out <- parts[1]
  for (p in parts[-1]) { k <- k + 1L; out <- paste0(out, "$", k, p) }
  sub(" $", "", out)
}

alias_strings <- function(s, m) {
  # AS 'Label' -> AS "Label"
  re <- "(?i)\\bAS\\s+\001(\\d+)\001"
  hits <- gregexpr(re, s, perl = TRUE)[[1]]
  if (hits[1] == -1) return(s)
  caps <- regmatches(s, gregexpr(re, s, perl = TRUE))[[1]]
  for (cp in caps) {
    k <- as.integer(sub(".*\001(\\d+)\001.*", "\\1", cp))
    lit <- m$lits[k]
    if (!startsWith(lit, "'")) next
    m_new <- paste0('"', gsub('"', '""', lit_value(lit), fixed = TRUE), '"')
    s <- sub(cp, paste0("AS ", m_new), s, fixed = TRUE)
  }
  s
}

append_clause <- function(s, clause) {
  s <- sub(";\\s*$", "", s)
  if (grepl("\\bRETURNING\\b", s, ignore.case = TRUE))
    return(sub("(?i)\\s+RETURNING\\b", paste0(clause, " RETURNING"), s, perl = TRUE))
  paste0(s, clause)
}

ddl_types <- function(s) {
  r <- function(pat, rep) s <<- gsub(pat, rep, s, perl = TRUE, ignore.case = TRUE)
  r("\\bINTEGER\\s+PRIMARY\\s+KEY\\s+AUTOINCREMENT\\b", "BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY")
  r("\\bINTEGER\\s+PRIMARY\\s+KEY\\b(?!\\s*\\()", "BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY")
  r("\\bAUTOINCREMENT\\b", "")
  r("\\bWITHOUT\\s+ROWID\\b", "")
  r("\\bCOLLATE\\s+NOCASE\\b", "")
  r("\\bDEFAULT\\s+(?:\\(\\s*CURRENT_TIMESTAMP\\s*\\)|CURRENT_TIMESTAMP\\b)", "DEFAULT to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS')")
  r("\\bDEFAULT\\s+(?:\\(\\s*CURRENT_DATE\\s*\\)|CURRENT_DATE\\b)", "DEFAULT to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD')")
  r("\\bDEFAULT\\s+TRUE\\b", "DEFAULT 1")
  r("\\bDEFAULT\\s+FALSE\\b", "DEFAULT 0")
  # column types: only right after a column name, so a column called "date" keeps its name
  col <- "((?:^|[(,]|\\bADD\\s+COLUMN|\\bADD)\\s*(?:[A-Za-z_][A-Za-z0-9_]*|\001\\d+\001)\\s+)"
  types <- c("DATETIME" = "TEXT", "TIMESTAMP" = "TEXT", "DATE" = "TEXT", "TIME" = "TEXT",
             "REAL" = "DOUBLE PRECISION", "DOUBLE(?!\\s+PRECISION)" = "DOUBLE PRECISION", "FLOAT" = "DOUBLE PRECISION",
             "BOOLEAN" = "INTEGER", "BOOL" = "INTEGER", "TINYINT" = "INTEGER", "BLOB" = "BYTEA")
  for (t in names(types)) r(paste0(col, t, "\\b(?!\\s*\\()"), paste0("\\1", types[[t]]))
  s
}

pragma_sql <- function(trimmed, m) {
  body <- sub("^PRAGMA\\s+", "", sub(";\\s*$", "", trimmed), ignore.case = TRUE)
  arg <- function() {
    a <- sub("^[A-Za-z_]+\\s*\\(\\s*(.*?)\\s*\\)\\s*$", "\\1", body, perl = TRUE)
    if (grepl("^\001\\d+\001$", a)) a <- lit_value(m$lits[as.integer(gsub("\001", "", a))])
    gsub("[^A-Za-z0-9_]", "", a)
  }
  if (grepl("^table_info\\s*\\(", body, ignore.case = TRUE)) {
    t <- arg()
    return(sprintf(paste(
      "SELECT (c.ordinal_position - 1)::integer AS cid, c.column_name::text AS name, upper(c.data_type)::text AS type,",
      "(c.is_nullable = 'NO')::integer AS notnull, c.column_default::text AS dflt_value,",
      "(CASE WHEN EXISTS (SELECT 1 FROM information_schema.table_constraints tc",
      "  JOIN information_schema.key_column_usage k ON k.constraint_name = tc.constraint_name AND k.table_schema = tc.table_schema",
      "  WHERE tc.constraint_type = 'PRIMARY KEY' AND tc.table_schema = c.table_schema AND tc.table_name = c.table_name",
      "  AND k.column_name = c.column_name) THEN 1 ELSE 0 END)::integer AS pk",
      "FROM information_schema.columns c WHERE c.table_schema = current_schema() AND c.table_name = '%s'",
      "ORDER BY c.ordinal_position"), t))
  }
  if (grepl("^(integrity_check|quick_check)", body, ignore.case = TRUE)) return("SELECT 'ok'::text AS integrity_check")
  if (grepl("^foreign_key_check", body, ignore.case = TRUE))
    return("SELECT NULL::text AS \"table\", NULL::integer AS rowid, NULL::text AS parent, NULL::integer AS fkid WHERE FALSE")
  if (grepl("^index_list\\s*\\(", body, ignore.case = TRUE)) {
    t <- arg()
    return(sprintf("SELECT 0 AS seq, indexname::text AS name, (indexdef ILIKE 'CREATE UNIQUE%%')::integer AS \"unique\" FROM pg_indexes WHERE schemaname = current_schema() AND tablename = '%s'", t))
  }
  # journal_mode, busy_timeout, foreign_keys, synchronous ...: no PostgreSQL meaning
  "SELECT NULL::text AS pragma WHERE FALSE"
}

replace_conflict_clause <- function(s, con) {
  mm <- regmatches(s, regexec("(?i)INSERT\\s+INTO\\s+([A-Za-z_][A-Za-z0-9_]*)\\s*\\(([^)]*)\\)", s, perl = TRUE))[[1]]
  if (length(mm) < 3 || is.null(con)) return(NULL)
  table <- mm[2]
  cols <- trimws(strsplit(mm[3], ",", fixed = TRUE)[[1]])
  keys <- unique_keys(con, table)
  target <- NULL
  for (k in keys) if (all(k %in% cols)) { target <- k; break }
  if (is.null(target)) return(NULL)
  upd <- setdiff(cols, target)
  if (!length(upd)) return(sprintf(" ON CONFLICT (%s) DO NOTHING", paste(target, collapse = ", ")))
  sprintf(" ON CONFLICT (%s) DO UPDATE SET %s", paste(target, collapse = ", "),
          paste(sprintf("%s = EXCLUDED.%s", upd, upd), collapse = ", "))
}

.compat_keys <- new.env(parent = emptyenv())

# Primary key first, then unique indexes; each a character vector of columns.
unique_keys <- function(con, table) {
  if (!is.null(.compat_keys[[table]])) return(.compat_keys[[table]])
  q <- paste(
    "SELECT i.indisprimary AS pk, i.indexrelid::text AS idx, a.attname::text AS col, array_position(i.indkey, a.attnum) AS pos",
    "FROM pg_index i JOIN pg_class t ON t.oid = i.indrelid JOIN pg_namespace n ON n.oid = t.relnamespace",
    "JOIN pg_attribute a ON a.attrelid = t.oid AND a.attnum = ANY(i.indkey)",
    "WHERE i.indisunique AND n.nspname = current_schema() AND t.relname = $1 ORDER BY i.indisprimary DESC, idx, pos")
  d <- tryCatch(methods::getMethod("dbSendQuery", "PqConnection")(con, q, params = list(table)),
                error = function(e) NULL)
  if (is.null(d)) return(list())
  res <- DBI::dbFetch(d); DBI::dbClearResult(d)
  keys <- unname(split(res$col, factor(res$idx, levels = unique(res$idx))))
  .compat_keys[[table]] <- keys
  keys
}

#' Install the SQLite compatibility functions in PostgreSQL
#'
#' Creates (or replaces) the `brass_compat` schema with SQLite's date and
#' string functions, so a `sqlite_compat` pool can run SQL written for SQLite.
#' Run it once per database, as a role allowed to create schemas.
#'
#' @param pool Pool name of a PostgreSQL pool.
#' @param grant_to Logins that will use the functions (the app's login when
#'   the installer is the owner), granted `USAGE` on the schema.
#' @return `TRUE` invisibly.
#' @export
#' @examplesIf nzchar(Sys.getenv("BRASSDB_PG_HOST"))
#' brass_pool(brass_config("postgres"))
#' brass_install_sqlite_compat()
#' brass_query("SELECT brass_compat.julianday('2026-01-01') AS d")
#' brass_close()
brass_install_sqlite_compat <- function(pool = "default", grant_to = character()) {
  ctx <- get_ctx(pool)
  if (ctx$engine != "postgres") brass_abort("brass_install_sqlite_compat() needs a PostgreSQL pool.", class = "brassdb_config")
  file <- system.file("sql", "postgres_sqlite_compat.sql", package = "BrassDB")
  sql <- paste(readLines(file, encoding = "UTF-8", warn = FALSE), collapse = "\n")
  stmts <- split_sql(sql)
  brass_with_connection(function(con) {
    raw <- methods::getMethod("dbSendQuery", "PqConnection")
    for (s in stmts) { r <- raw(con, s, immediate = TRUE); DBI::dbClearResult(r) }
    for (g in grant_to) {
      r <- raw(con, paste("GRANT USAGE ON SCHEMA brass_compat TO", DBI::dbQuoteIdentifier(con, g)), immediate = TRUE)
      DBI::dbClearResult(r)
    }
  }, pool = ctx)
  invisible(TRUE)
}
