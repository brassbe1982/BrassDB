#' Apply versioned migrations
#'
#' Reads migration files from `dir`, applies the ones not yet recorded, in
#' order, and records each in the `schema_migrations` table. That table has
#' the same columns as the CAIMS registry, plus a `checksum` column, so an
#' existing CAIMS database keeps its history.
#'
#' File names: `NNNN_name.sql` runs on every engine. Where the SQL differs,
#' write `NNNN_name.sqlite.sql` and `NNNN_name.postgres.sql`; the file for the
#' pool's engine wins over the shared one. `NNNN` orders the migrations, and
#' `NNNN_name` is the key stored in the registry.
#'
#' A migration can also be R code, `NNNN_name.R` (or `.sqlite.R`,
#' `.postgres.R`), for changes SQL cannot express on its own: a column added
#' only when missing, a data fix computed in R, or a legacy initialisation
#' routine taken over as the baseline. The file is evaluated in a new
#' environment whose parent is `envir`, with `con` (the transaction's
#' connection) and `pool` (the pool name) defined. Code in it that calls
#' [brass_connect()] on the same pool gets the same connection, so it runs in
#' the migration's transaction.
#'
#' Each migration runs in its own transaction together with its registry row,
#' so a failure leaves neither half-applied. A lock stops two processes from
#' migrating at once: `pg_advisory_xact_lock()` on PostgreSQL, the write lock
#' of `BEGIN IMMEDIATE` on SQLite. A migration already applied whose file has
#' since changed raises `brassdb_migration_changed`: write a new migration
#' instead of editing an old one.
#'
#' @param dir Folder holding the migration files.
#' @param pool Pool name.
#' @param target Stop after this key, or `NULL` to apply all.
#' @param dry_run If `TRUE`, report what would run without changing anything.
#' @param applied_by,app_version Recorded in the registry.
#' @param envir Parent environment for R migrations.
#' @return A data frame of the migrations applied (or, with `dry_run`, pending).
#' @export
#' @examples
#' dir <- file.path(tempdir(), "migrate-example")
#' dir.create(dir, showWarnings = FALSE)
#' writeLines("CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT)",
#'            file.path(dir, "0001_notes.sql"))
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_migrate(dir, dry_run = TRUE)
#' brass_migrate(dir)
#' brass_close()
brass_migrate <- function(dir, pool = "default", target = NULL, dry_run = FALSE,
                          applied_by = "BrassDB", app_version = NA_character_, envir = parent.frame()) {
  ctx <- get_ctx(pool)
  ensure_registry(ctx)
  plan <- migration_plan(dir, ctx)
  check_changed(plan)
  todo <- plan[plan$state == "pending", ]
  if (!is.null(target)) {
    if (!target %in% plan$key) brass_abort(sprintf("Unknown migration target '%s'.", target), class = "brassdb_migration")
    todo <- todo[todo$order <= plan$order[plan$key == target], ]
  }
  if (dry_run || !nrow(todo)) return(todo[, c("key", "file", "checksum")])
  for (i in seq_len(nrow(todo))) {
    m <- todo[i, ]
    is_r <- grepl("\\.R$", m$file)
    statements <- if (is_r) character() else split_sql(read_text(m$path))
    brass_transaction(function(con) {
      take_migration_lock(ctx)
      # another process may have applied it while we waited for the lock
      done <- brass_query("SELECT 1 FROM schema_migrations WHERE migration_key = ?", list(m$key), pool = pool)
      if (nrow(done)) return(invisible())
      if (is_r) {
        env <- new.env(parent = envir)
        env$con <- con
        env$pool <- ctx$name
        exprs <- parse(m$path, keep.source = FALSE, encoding = "UTF-8")
        for (e in exprs) eval(e, env)
      }
      for (s in statements) brass_execute(s, pool = pool)
      brass_execute(
        "INSERT INTO schema_migrations (migration_key, migration_name, app_version, status, applied_at, applied_by, details, checksum)
         VALUES (?, ?, ?, 'applied', ?, ?, ?, ?)",
        list(m$key, m$name, app_version, now_text(ctx), applied_by,
             if (is_r) sprintf("%s (R)", m$file) else sprintf("%s (%d statements)", m$file, length(statements)), m$checksum), pool = pool)
    }, pool = pool)
  }
  todo[, c("key", "file", "checksum")]
}

#' Migration status
#'
#' @inheritParams brass_migrate
#' @return A data frame with one row per migration file and per registry row
#'   without a file (for example CAIMS history), and a `state` of `applied`,
#'   `pending`, `changed` or `recorded_only`.
#' @export
#' @examples
#' dir <- file.path(tempdir(), "status-example")
#' dir.create(dir, showWarnings = FALSE)
#' writeLines("CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT)",
#'            file.path(dir, "0001_notes.sql"))
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_migration_status(dir)
#' brass_migrate(dir)
#' brass_migration_status(dir)
#' brass_close()
brass_migration_status <- function(dir, pool = "default") {
  ctx <- get_ctx(pool)
  ensure_registry(ctx)
  plan <- migration_plan(dir, ctx)
  reg <- brass_query("SELECT migration_key, status, applied_at, checksum FROM schema_migrations", pool = pool)
  extra <- reg[!reg$migration_key %in% plan$key, ]
  rbind(
    plan[, c("key", "file", "state", "applied_at")],
    if (nrow(extra)) data.frame(key = extra$migration_key, file = NA_character_, state = "recorded_only",
                                applied_at = as.character(extra$applied_at))
  )
}

registry_ddl <- function(engine) {
  if (engine == "sqlite") {
    "CREATE TABLE IF NOT EXISTS schema_migrations (
      id INTEGER PRIMARY KEY AUTOINCREMENT, migration_key TEXT UNIQUE NOT NULL,
      migration_name TEXT NOT NULL, app_version TEXT, status TEXT DEFAULT 'applied',
      applied_at DATETIME DEFAULT CURRENT_TIMESTAMP, applied_by TEXT DEFAULT 'System',
      details TEXT, checksum TEXT)"
  } else {
    "CREATE TABLE IF NOT EXISTS schema_migrations (
      id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY, migration_key TEXT UNIQUE NOT NULL,
      migration_name TEXT NOT NULL, app_version TEXT, status TEXT DEFAULT 'applied',
      applied_at TIMESTAMPTZ DEFAULT now(), applied_by TEXT DEFAULT 'System',
      details TEXT, checksum TEXT)"
  }
}

ensure_registry <- function(ctx) {
  brass_execute(registry_ddl(ctx$engine), pool = ctx)
  cols <- column_names(ctx, "schema_migrations")
  if (!"checksum" %in% cols) brass_execute("ALTER TABLE schema_migrations ADD COLUMN checksum TEXT", pool = ctx)
}

column_names <- function(ctx, table) {
  brass_with_connection(function(con) DBI::dbListFields(con, table), pool = ctx)
}

take_migration_lock <- function(ctx) {
  # SQLite: BEGIN IMMEDIATE already holds the database write lock
  if (ctx$engine == "postgres") brass_query("SELECT pg_advisory_xact_lock(7428310019) AS locked", pool = ctx)
  invisible()
}

migration_plan <- function(dir, ctx) {
  if (!dir.exists(dir)) brass_abort(sprintf("Migration folder not found: %s", dir), class = "brassdb_migration")
  files <- list.files(dir, pattern = "^[0-9]+_.+\\.(sql|R)$")
  info <- data.frame(file = files, stringsAsFactors = FALSE)
  info$engine <- ifelse(grepl("\\.sqlite\\.(sql|R)$", files), "sqlite",
                        ifelse(grepl("\\.postgres\\.(sql|R)$", files), "postgres", "all"))
  info$key <- sub("(\\.(sqlite|postgres))?\\.(sql|R)$", "", files)
  info <- info[info$engine %in% c("all", ctx$engine), ]
  # the engine-specific file wins over the shared one
  info <- info[order(info$key, info$engine == "all"), ]
  info <- info[!duplicated(info$key), ]
  info$order <- as.numeric(sub("_.*$", "", info$key))
  info <- info[order(info$order, info$key), ]
  if (anyDuplicated(info$order)) {
    d <- info$key[info$order %in% info$order[duplicated(info$order)]]
    brass_abort(paste("Two migrations share a number:", paste(d, collapse = ", ")), class = "brassdb_migration")
  }
  info$name <- gsub("_", " ", sub("^[0-9]+_", "", info$key))
  info$path <- file.path(dir, info$file)
  info$checksum <- vapply(info$path, function(p) sha256_text(read_text(p)), "")
  reg <- brass_query("SELECT migration_key, checksum, applied_at FROM schema_migrations", pool = ctx)
  hit <- match(info$key, reg$migration_key)
  info$applied_at <- as.character(reg$applied_at[hit])
  rec <- reg$checksum[hit]
  info$state <- ifelse(is.na(hit), "pending",
                       ifelse(!is.na(rec) & nzchar(rec) & rec != info$checksum, "changed", "applied"))
  rownames(info) <- NULL
  info
}

check_changed <- function(plan) {
  ch <- plan$key[plan$state == "changed"]
  if (length(ch)) brass_abort(paste0("Applied migration files have changed since they ran: ", paste(ch, collapse = ", "),
                                     ". Write a new migration instead."), class = c("brassdb_migration_changed", "brassdb_migration"))
}

# Normalise line endings so a file checked out on Windows and Linux has one checksum
read_text <- function(path) {
  txt <- readLines(path, encoding = "UTF-8", warn = FALSE)
  paste(txt, collapse = "\n")
}

sha256_text <- function(x) {
  f <- tempfile(); on.exit(unlink(f))
  writeBin(charToRaw(enc2utf8(x)), f)
  hash <- if (exists("sha256sum", envir = asNamespace("tools"))) get("sha256sum", envir = asNamespace("tools")) else tools::md5sum
  unname(hash(f))
}

now_text <- function(ctx) {
  if (ctx$engine == "sqlite") format(Sys.time(), "%Y-%m-%d %H:%M:%S", tz = "UTC") else Sys.time()
}
