#' Back up a database online
#'
#' SQLite: copies the live database with SQLite's online backup interface
#' (safe while the app is writing, unlike `file.copy()`), then runs
#' `PRAGMA integrity_check` on the copy. PostgreSQL: runs `pg_dump` in custom
#' format, then lists the archive with `pg_restore --list` to prove it reads.
#'
#' A manifest (`<file>.manifest`, DCF) is written beside the backup with the
#' engine, time, size, SHA-256 and the row count of every table. The counts
#' describe the backup itself, also while the app is writing: on PostgreSQL
#' they are read in the snapshot `pg_dump` exports from, on SQLite in the
#' copy. [brass_restore()]
#' checks it before touching live data.
#'
#' @param file Destination file.
#' @param pool Pool name.
#' @param pg_dump Path to `pg_dump` (PostgreSQL only).
#' @return The manifest as a list, invisibly.
#' @export
#' @examples
#' db <- tempfile(fileext = ".db")
#' brass_pool(brass_config("sqlite", path = db))
#' brass_execute("CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)")
#' brass_execute("INSERT INTO t (v) VALUES ('a')")
#' file <- file.path(tempdir(), "backup-example.db")
#' unlink(file)
#' brass_backup(file)
#' brass_check_backup(file)
#' brass_close()
brass_backup <- function(file, pool = "default", pg_dump = Sys.which("pg_dump")) {
  ctx <- get_ctx(pool)
  dir.create(dirname(file), showWarnings = FALSE, recursive = TRUE)
  if (file.exists(file)) brass_abort(sprintf("Backup file already exists: %s", file), class = "brassdb_backup")
  if (ctx$engine == "sqlite") {
    brass_with_connection(function(con) {
      dest <- DBI::dbConnect(RSQLite::SQLite(), file)
      on.exit(DBI::dbDisconnect(dest))
      RSQLite::sqliteCopyDatabase(con, dest)
    }, pool = pool)
    check_sqlite_file(file)
    # counted in the copy, so the manifest describes the backup itself and not
    # the live database a moment later
    counts <- sqlite_file_counts(file)
  } else {
    # One snapshot for the row counts and for pg_dump: on a database in use
    # the manifest then matches the archive row for row.
    cfg <- ctx$config
    who <- if (!is.null(cfg$backup_user)) list(cfg$backup_user, cfg$backup_password) else list(cfg$user, cfg$password)
    snap_con <- do.call(DBI::dbConnect, c(list(RPostgres::Postgres()), pg_args(cfg, who[[1]], who[[2]])))
    on.exit(try(DBI::dbDisconnect(snap_con), silent = TRUE), add = TRUE)
    if (cfg$schema != "public") DBI::dbExecute(snap_con, paste0("SET search_path = ", DBI::dbQuoteIdentifier(snap_con, cfg$schema)))
    DBI::dbExecute(snap_con, "BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY")
    snapshot <- DBI::dbGetQuery(snap_con, "SELECT pg_export_snapshot() AS s")$s
    tabs <- DBI::dbGetQuery(snap_con, "SELECT tablename AS name FROM pg_tables WHERE schemaname = current_schema() ORDER BY tablename")$name
    counts <- vapply(tabs, function(t) as.numeric(DBI::dbGetQuery(snap_con, sprintf("SELECT COUNT(*) AS n FROM %s", DBI::dbQuoteIdentifier(snap_con, t)))$n), 0)
    out <- tryCatch(pg_run(ctx, pg_dump, c("--format=custom", "--no-owner", "--no-privileges", paste0("--snapshot=", snapshot), paste0("--file=", file)), as_backup = TRUE),
                    error = function(e) {
                      unlink(file)
                      if (grepl("row-level security", conditionMessage(e), fixed = TRUE))
                        brass_abort(paste("pg_dump cannot read every row: tables have row-level security (clinic scoping).",
                                          "Back up with a login that bypasses it: set `backup_user` (BRASSDB_PG_BACKUP_USER) to a role with BYPASSRLS."),
                                    class = "brassdb_backup", parent = e)
                      stop(e)
                    })
    try(DBI::dbExecute(snap_con, "COMMIT"), silent = TRUE)
    pg_list_archive(ctx, file)
  }
  manifest <- list(engine = ctx$engine, created = format(Sys.time(), "%Y-%m-%d %H:%M:%S", tz = "UTC"),
                   bytes = file.size(file), sha256 = file_hash(file))
  manifest$tables <- paste(names(counts), format(counts, scientific = FALSE, trim = TRUE), sep = "=", collapse = ";")
  write.dcf(as.data.frame(manifest, stringsAsFactors = FALSE), paste0(file, ".manifest"))
  invisible(manifest)
}

#' Restore a database from a BrassDB backup
#'
#' Verifies the backup first: its manifest, SHA-256, and an engine check
#' (`PRAGMA integrity_check` on SQLite, `pg_restore --list` on PostgreSQL).
#' Live data is replaced only if every check passes. By default a safety
#' backup of the current database is taken first.
#'
#' SQLite: the backup is copied into the live file through the online backup
#' interface, so pooled connections stay valid and see the restored data.
#' PostgreSQL: `pg_restore --clean --if-exists --single-transaction`, so a
#' failure leaves the database as it was.
#'
#' @param file A backup written by [brass_backup()].
#' @param pool Pool name.
#' @param safety_backup Take a backup of the current data first. Its path is
#'   returned.
#' @param require_manifest If `FALSE`, a SQLite file without a manifest (for
#'   example an older backup made by `file.copy()`) is accepted after
#'   `PRAGMA integrity_check` passes.
#' @param pg_restore Path to `pg_restore` (PostgreSQL only).
#' @return A list: `restored` (`TRUE`), `tables` (row counts after restore),
#'   `safety_backup` (path or `NA`).
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_execute("CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)")
#' brass_execute("INSERT INTO t (v) VALUES ('kept')")
#' file <- file.path(tempdir(), "restore-example.db")
#' unlink(file)
#' brass_backup(file)
#' brass_execute("DELETE FROM t")
#' brass_restore(file, safety_backup = FALSE)
#' brass_query("SELECT v FROM t")
#' brass_close()
brass_restore <- function(file, pool = "default", safety_backup = TRUE, require_manifest = TRUE,
                          pg_restore = Sys.which("pg_restore")) {
  ctx <- get_ctx(pool)
  if (!file.exists(file)) brass_abort(sprintf("Backup file not found: %s", file), class = "brassdb_backup")
  mf <- paste0(file, ".manifest")
  manifest <- NULL
  if (file.exists(mf)) {
    manifest <- as.list(read.dcf(mf)[1, ])
    if (manifest$engine != ctx$engine) brass_abort(sprintf("Backup is for %s, pool is %s.", manifest$engine, ctx$engine), class = "brassdb_backup")
    if (!identical(file_hash(file), manifest$sha256)) brass_abort("Backup checksum does not match its manifest; the file is damaged or was changed.",
                                                                  class = "brassdb_backup")
  } else if (isTRUE(require_manifest)) {
    brass_abort("Backup has no manifest; refusing to restore an unverified file.", class = "brassdb_backup")
  } else if (ctx$engine != "sqlite") {
    brass_abort("A PostgreSQL backup needs its manifest.", class = "brassdb_backup")
  }
  if (ctx$engine == "sqlite") check_sqlite_file(file) else pg_list_archive(ctx, file, pg_restore)
  if (!is.null(ctx$tx_con)) brass_abort("brass_restore() cannot run inside a transaction.", class = "brassdb_backup")

  safety <- NA_character_
  if (isTRUE(safety_backup)) {
    safety <- paste0(sub("(\\.[A-Za-z0-9]+)?$", "", file), "-before-restore-", format(Sys.time(), "%Y%m%d-%H%M%S"),
                     if (ctx$engine == "sqlite") ".db" else ".dump")
    brass_backup(safety, pool = pool)
  }
  if (ctx$engine == "sqlite") {
    brass_with_connection(function(con) {
      srcc <- DBI::dbConnect(RSQLite::SQLite(), file, flags = RSQLite::SQLITE_RO)
      on.exit(DBI::dbDisconnect(srcc))
      RSQLite::sqliteCopyDatabase(srcc, con)
    }, pool = pool)
  } else {
    pg_run(ctx, pg_restore, c("--clean", "--if-exists", "--single-transaction", "--no-owner", "--no-privileges",
                              paste0("--dbname=", ctx$config$dbname), file), dbname_arg = FALSE)
  }
  counts <- table_counts(ctx)
  expected <- manifest_counts(manifest$tables)   # empty without a manifest
  common <- intersect(names(expected), names(counts))
  if (!all(counts[common] == expected[common]))
    brass_abort("Row counts after restore differ from the backup manifest.", class = "brassdb_backup")
  list(restored = TRUE, tables = counts, safety_backup = safety)
}

check_sqlite_file <- function(file, tables = NULL) {
  con <- DBI::dbConnect(RSQLite::SQLite(), file, flags = RSQLite::SQLITE_RO)
  on.exit(DBI::dbDisconnect(con))
  res <- DBI::dbGetQuery(con, "PRAGMA integrity_check")[[1]]
  if (!identical(res, "ok")) brass_abort(paste("SQLite integrity check failed:", paste(res, collapse = "; ")), class = "brassdb_backup")
  missing <- tables[!vapply(tables, function(t) DBI::dbExistsTable(con, t), logical(1))]
  if (length(missing)) brass_abort(paste("SQLite file lacks tables:", paste(missing, collapse = ", ")), class = "brassdb_backup")
  invisible(TRUE)
}

#' Check a SQLite file before using it
#'
#' Opens the file read-only, runs `PRAGMA integrity_check`, and checks that
#' the given tables exist. For backup files and uploads, which are not pooled.
#'
#' @param file SQLite file.
#' @param tables Tables that must exist.
#' @return `TRUE` if the file passes, `FALSE` otherwise.
#' @export
#' @examples
#' db <- tempfile(fileext = ".db")
#' brass_pool(brass_config("sqlite", path = db))
#' brass_execute("CREATE TABLE t (id INTEGER)")
#' brass_close()
#' brass_check_sqlite_file(db)
#' brass_check_sqlite_file(db, tables = "missing")
brass_check_sqlite_file <- function(file, tables = NULL) {
  isTRUE(tryCatch(check_sqlite_file(file, tables), error = function(e) FALSE))
}

#' Check a backup file before restoring it
#'
#' For a SQLite pool, the file is a SQLite database: it is opened read-only,
#' checked with `PRAGMA integrity_check`, and must hold `tables`. For a
#' PostgreSQL pool, the file is a `pg_dump` archive: `pg_restore --list` must
#' read it and list the data of `tables`.
#'
#' @param file Backup file, as written by [brass_backup()].
#' @param pool Pool the backup would be restored into.
#' @param tables Tables that must be in the backup.
#' @return `TRUE` if the file passes, `FALSE` otherwise.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_execute("CREATE TABLE t (id INTEGER PRIMARY KEY)")
#' file <- file.path(tempdir(), "check-example.db")
#' unlink(file)
#' brass_backup(file)
#' brass_check_backup(file)
#' brass_check_backup(file, tables = "t")
#' brass_close()
brass_check_backup <- function(file, pool = "default", tables = NULL) {
  ctx <- get_ctx(pool)
  if (!file.exists(file)) return(FALSE)
  if (ctx$engine == "sqlite") return(brass_check_sqlite_file(file, tables))
  tool <- Sys.which("pg_restore")
  if (!nzchar(tool)) return(FALSE)
  out <- suppressWarnings(system2(tool, c("--list", shQuote(file)), stdout = TRUE, stderr = TRUE))
  status <- attr(out, "status")
  if (!is.null(status) && status != 0) return(FALSE)
  data <- out[grepl("TABLE DATA", out, fixed = TRUE)]
  all(vapply(tables, function(t) any(grepl(paste0(" ", t, " "), data, fixed = TRUE)), logical(1)))
}

# Row counts per table. With `as_backup` and a backup login configured, they
# are read as that login, which sees every row (row-level security bypassed),
# as pg_dump does.
table_counts <- function(ctx, as_backup = FALSE) {
  if (ctx$engine == "postgres" && isTRUE(as_backup) && !is.null(ctx$config$backup_user)) {
    cfg <- ctx$config
    con <- do.call(DBI::dbConnect, c(list(RPostgres::Postgres()), pg_args(cfg, cfg$backup_user, cfg$backup_password)))
    on.exit(DBI::dbDisconnect(con))
    if (cfg$schema != "public") DBI::dbExecute(con, paste0("SET search_path = ", DBI::dbQuoteIdentifier(con, cfg$schema)))
    tabs <- DBI::dbGetQuery(con, "SELECT tablename AS name FROM pg_tables WHERE schemaname = current_schema() ORDER BY tablename")$name
    return(vapply(tabs, function(t) as.integer(DBI::dbGetQuery(con, sprintf("SELECT COUNT(*) AS n FROM %s", DBI::dbQuoteIdentifier(con, t)))$n), 1L))
  }
  tabs <- if (ctx$engine == "sqlite") {
    brass_query("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name", pool = ctx)$name
  } else {
    brass_query("SELECT table_name AS name FROM information_schema.tables WHERE table_schema = current_schema() AND table_type = 'BASE TABLE' ORDER BY table_name", pool = ctx)$name
  }
  vapply(tabs, function(t) as.integer(brass_query(sprintf("SELECT COUNT(*) AS n FROM %s", brass_ident(t, pool = ctx)), pool = ctx)$n), 1L)
}

pg_args <- function(cfg, user, password) {
  a <- list(host = cfg$host, port = cfg$port, dbname = cfg$dbname, user = user)
  if (!is.null(password)) a$password <- password
  extra <- cfg$extra[intersect(names(cfg$extra), c("sslmode", "options", "sslrootcert"))]
  c(a, extra)
}

sqlite_file_counts <- function(file) {
  con <- DBI::dbConnect(RSQLite::SQLite(), file, flags = RSQLite::SQLITE_RO)
  on.exit(DBI::dbDisconnect(con))
  tabs <- DBI::dbGetQuery(con, "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name")$name
  vapply(tabs, function(t) as.numeric(DBI::dbGetQuery(con, sprintf("SELECT COUNT(*) AS n FROM %s", DBI::dbQuoteIdentifier(con, t)))$n), 0)
}

manifest_counts <- function(x) {
  if (is.null(x) || is.na(x) || !nzchar(x)) return(integer())
  p <- strsplit(strsplit(x, ";", fixed = TRUE)[[1]], "=", fixed = TRUE)
  stats::setNames(as.integer(vapply(p, `[`, "", 2)), vapply(p, `[`, "", 1))
}

file_hash <- function(f) {
  hash <- if (exists("sha256sum", envir = asNamespace("tools"))) get("sha256sum", envir = asNamespace("tools")) else tools::md5sum
  unname(hash(f))
}

# Run a PostgreSQL client tool with the pool's connection settings. The
# password goes through PGPASSWORD for this call only, never on the command line.
pg_run <- function(ctx, tool, args, dbname_arg = TRUE, as_backup = FALSE) {
  if (!nzchar(tool)) brass_abort("PostgreSQL client tool not found; install the PostgreSQL client or pass its path.",
                                 class = "brassdb_backup")
  cfg <- ctx$config
  # pg_dump runs as the backup login when one is set (it must see every row)
  if (isTRUE(as_backup) && !is.null(cfg$backup_user)) { cfg$user <- cfg$backup_user; cfg$password <- cfg$backup_password }
  conn <- c(paste0("--host=", cfg$host), paste0("--port=", cfg$port))
  if (!is.null(cfg$user)) conn <- c(conn, paste0("--username=", cfg$user))
  if (dbname_arg) conn <- c(conn, paste0("--dbname=", cfg$dbname))
  schema <- pg_schema_option(cfg)
  if (!is.na(schema) && basename(tool) %in% c("pg_dump", "pg_dump.exe")) conn <- c(conn, paste0("--schema=", schema))
  # system2(env =) is ignored on Windows, so set the variables for this call and restore them
  vars <- c(PGPASSWORD = cfg$password %||% NA_character_, PGOPTIONS = cfg$extra$options %||% NA_character_)
  vars <- vars[!is.na(vars)]
  if (length(vars)) {
    old <- Sys.getenv(names(vars), unset = NA)
    do.call(Sys.setenv, as.list(vars))
    on.exit(for (n in names(old)) if (is.na(old[[n]])) Sys.unsetenv(n) else do.call(Sys.setenv, stats::setNames(list(old[[n]]), n)), add = TRUE)
  }
  out <- suppressWarnings(system2(tool, c("--no-password", conn, args), stdout = TRUE, stderr = TRUE))
  status <- attr(out, "status")
  if (!is.null(status) && status != 0)
    brass_abort(sprintf("%s failed: %s", basename(tool), paste(utils::tail(out, 5), collapse = " | ")), class = "brassdb_backup")
  invisible(out)
}

pg_schema_option <- function(cfg) {
  o <- cfg$extra$options
  if (is.null(o)) return(NA_character_)
  m <- regmatches(o, regexpr("search_path=([A-Za-z0-9_]+)", o))
  if (length(m)) sub("search_path=", "", m) else NA_character_
}

pg_list_archive <- function(ctx, file, tool = Sys.which("pg_restore")) {
  if (!nzchar(tool)) brass_abort("pg_restore not found.", class = "brassdb_backup")
  out <- suppressWarnings(system2(tool, c("--list", file), stdout = TRUE, stderr = TRUE))
  status <- attr(out, "status")
  if ((!is.null(status) && status != 0) || !any(grepl("TABLE DATA", out)) && !any(grepl("TABLE", out)))
    brass_abort(paste("pg_restore cannot read the archive:", paste(utils::head(out, 3), collapse = " | ")), class = "brassdb_backup")
  invisible(TRUE)
}
