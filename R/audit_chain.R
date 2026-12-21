#' Tamper-evident audit log
#'
#' Seals audit rows into a hash chain: each sealed row gets a sequence number
#' and the SHA-256 of its own values joined to the previous row's hash. Change,
#' delete or insert any sealed row and [brass_audit_verify()] reports the first
#' place the chain breaks.
#'
#' Rows are written as before by [brass_audit()], with no extra lock, so
#' audited transactions still run side by side. A sealer, usually the job
#' worker every minute, calls `brass_audit_seal()`, which takes the rows not
#' yet sealed in the order they were committed and chains them. Rows wait at
#' most one sealing interval unprotected.
#'
#' Whoever can rewrite the whole table could also recompute the chain. Two
#' things close that gap: every seal records the head of the chain in
#' `brass_audit_anchor`, and `anchor_file` appends the same line to a file
#' outside the database (the backup disk, the offsite copy). Verifying against
#' that file proves the database still holds the chain that was sealed then.
#' On PostgreSQL, also revoke `UPDATE` and `DELETE` on the audit table from
#' the app login: `brass_audit_chain_setup(app_role = )` does it and grants
#' it only the two chain columns the sealer writes.
#'
#' The hash covers every column of the audit table except the two chain
#' columns, by name, as the database renders them as text. A chain sealed on
#' SQLite is verified on SQLite: after moving a database to PostgreSQL, seal
#' it again from the start with `brass_audit_seal(restart = TRUE)` once.
#'
#' @param app_role PostgreSQL role of the app login, to lose `UPDATE` and
#'   `DELETE` on the audit table except the chain columns. `NULL` leaves
#'   grants alone.
#' @param pool Pool name.
#' @return `brass_audit_chain_setup()`: `TRUE`, invisibly.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_audit_setup(); brass_audit_chain_setup()
#' brass_with_actor("caissiere", function() brass_audit("payment", "caisse", record_id = 1))
#' brass_audit_seal()
#' brass_audit_verify()$ok
#' brass_close()
brass_audit_chain_setup <- function(app_role = NULL, pool = "default") {
  ctx <- get_ctx(pool)
  tbl <- ctx$config$audit_table
  cols <- brass_with_connection(function(con) DBI::dbListFields(con, tbl), pool = pool)
  big <- if (ctx$engine == "sqlite") "INTEGER" else "BIGINT"
  if (!"chain_seq" %in% cols) brass_execute(sprintf("ALTER TABLE %s ADD COLUMN chain_seq %s", tbl, big), pool = pool)
  if (!"chain_hash" %in% cols) brass_execute(sprintf("ALTER TABLE %s ADD COLUMN chain_hash TEXT", tbl), pool = pool)
  brass_execute(sprintf("CREATE UNIQUE INDEX IF NOT EXISTS idx_%s_chain_seq ON %s (chain_seq)", tbl, tbl), pool = pool)
  brass_execute(sprintf("CREATE INDEX IF NOT EXISTS idx_%s_unsealed ON %s (id) WHERE chain_seq IS NULL", tbl, tbl), pool = pool)
  brass_execute(sprintf("CREATE TABLE IF NOT EXISTS brass_audit_anchor (seq %s PRIMARY KEY, hash TEXT NOT NULL,
      rows %s NOT NULL, sealed_at TEXT NOT NULL)", big, big), pool = pool)
  if (!is.null(app_role) && ctx$engine == "postgres") {
    r <- brass_ident(app_role, pool = pool)
    brass_execute(sprintf("REVOKE UPDATE, DELETE, TRUNCATE ON %s FROM %s", tbl, r), pool = pool)
    brass_execute(sprintf("GRANT SELECT, INSERT ON %s TO %s", tbl, r), pool = pool)
    brass_execute(sprintf("GRANT UPDATE (chain_seq, chain_hash) ON %s TO %s", tbl, r), pool = pool)
    brass_execute(sprintf("REVOKE UPDATE, DELETE, TRUNCATE ON brass_audit_anchor FROM %s", r), pool = pool)
    brass_execute(sprintf("GRANT SELECT, INSERT ON brass_audit_anchor TO %s", r), pool = pool)
  }
  invisible(TRUE)
}

#' @rdname brass_audit_chain_setup
#' @param batch Most rows sealed in one call.
#' @param anchor_file Optional file outside the database to append the new
#'   chain head to (`seq,hash,rows,sealed_at`).
#' @param restart Drop the existing chain and seal every row again (after a
#'   move to another engine). Refused when `anchor_file` holds anchors, as it
#'   would no longer match.
#' @return `brass_audit_seal()`: a list with `sealed` (rows), `head_seq` and
#'   `head_hash`.
#' @export
brass_audit_seal <- function(batch = 5000L, anchor_file = NULL, restart = FALSE, pool = "default") {
  ctx <- get_ctx(pool)
  tbl <- ctx$config$audit_table
  brass_transaction(function() {
    if (ctx$engine == "postgres") brass_lock(paste0("brass_audit_seal:", tbl), pool = pool)
    if (isTRUE(restart)) {
      if (!is.null(anchor_file) && file.exists(anchor_file) && length(readLines(anchor_file, warn = FALSE)))
        brass_abort("`restart` would break the anchors already in `anchor_file`; use a new file.", class = "brassdb_audit")
      brass_execute(sprintf("UPDATE %s SET chain_seq = NULL, chain_hash = NULL", tbl), pool = pool)
      brass_execute("DELETE FROM brass_audit_anchor", pool = pool)
    }
    head <- brass_query(sprintf("SELECT chain_seq, chain_hash FROM %s WHERE chain_seq IS NOT NULL ORDER BY chain_seq DESC LIMIT 1", tbl), pool = pool)
    seq0 <- if (nrow(head)) as.numeric(head$chain_seq) else 0
    prev <- if (nrow(head)) head$chain_hash else ""
    rows <- brass_query(sprintf("SELECT %s FROM %s WHERE chain_seq IS NULL ORDER BY id LIMIT %d",
                                chain_select(ctx, tbl, pool), tbl, as.integer(batch)), pool = pool)
    if (!nrow(rows)) return(list(sealed = 0L, head_seq = seq0, head_hash = prev))
    seqs <- seq0 + seq_len(nrow(rows))
    hashes <- character(nrow(rows))
    for (i in seq_len(nrow(rows))) {
      prev <- chain_hash(prev, rows[i, , drop = FALSE])
      hashes[i] <- prev
    }
    brass_with_connection(function(con) {
      DBI::dbExecute(con, sprintf("UPDATE %s SET chain_seq = %s, chain_hash = %s WHERE id = %s", tbl,
                                  ph(ctx, 1), ph(ctx, 2), ph(ctx, 3)),
                     params = list(seqs, hashes, as.numeric(rows$id)))
    }, pool = pool)
    at <- utc_now()
    brass_execute("INSERT INTO brass_audit_anchor (seq, hash, rows, sealed_at) VALUES (?, ?, ?, ?)",
                  list(max(seqs), prev, length(seqs), at), pool = pool)
    if (!is.null(anchor_file)) {
      dir.create(dirname(anchor_file), recursive = TRUE, showWarnings = FALSE)
      cat(sprintf("%.0f,%s,%d,%s\n", max(seqs), prev, length(seqs), at), file = anchor_file, append = TRUE)
    }
    list(sealed = length(seqs), head_seq = max(seqs), head_hash = prev)
  }, pool = pool)
}

#' @rdname brass_audit_chain_setup
#' @param anchors Also compare the chain with the anchors in
#'   `brass_audit_anchor`, and with those in `anchor_file` when given.
#' @param chunk Rows read at a time.
#' @return `brass_audit_verify()`: a list with `ok`, `checked` (rows),
#'   `unsealed` (rows not yet sealed), `first_bad_seq` and `problem` (text, or
#'   `NA`).
#' @export
brass_audit_verify <- function(anchors = TRUE, anchor_file = NULL, chunk = 10000L, pool = "default") {
  ctx <- get_ctx(pool)
  tbl <- ctx$config$audit_table
  unsealed <- as.numeric(brass_query(sprintf("SELECT COUNT(*) AS n FROM %s WHERE chain_seq IS NULL", tbl), pool = pool)$n)
  bad <- function(seq, problem, checked) list(ok = FALSE, checked = checked, unsealed = unsealed, first_bad_seq = seq, problem = problem)
  sel <- chain_select(ctx, tbl, pool)
  prev <- ""; expect <- 1; checked <- 0
  heads <- numeric(); head_hash <- character()
  repeat {
    rows <- brass_query(sprintf("SELECT %s, chain_seq, chain_hash FROM %s WHERE chain_seq >= ? ORDER BY chain_seq LIMIT %d",
                                sel, tbl, as.integer(chunk)), list(expect), pool = pool)
    if (!nrow(rows)) break
    for (i in seq_len(nrow(rows))) {
      s <- as.numeric(rows$chain_seq[i])
      if (s != expect) return(bad(expect, sprintf("sealed row %.0f is missing", expect), checked))
      h <- chain_hash(prev, rows[i, setdiff(names(rows), c("chain_seq", "chain_hash")), drop = FALSE])
      if (!identical(h, rows$chain_hash[i]))
        return(bad(s, sprintf("row %.0f (audit id %s) does not match its hash: it was changed, or a row before it was", s, rows$id[i]), checked))
      prev <- h; expect <- expect + 1; checked <- checked + 1
      heads[length(heads) + 1L] <- s; head_hash[length(head_hash) + 1L] <- h
      if (length(heads) > 2L * chunk) { keep <- utils::tail(seq_along(heads), chunk); heads <- heads[keep]; head_hash <- head_hash[keep] }
    }
  }
  # anchors: every recorded head must be in the chain with the same hash
  check_anchor <- function(a, where) {
    if (!nrow(a)) return(NULL)
    for (j in seq_len(nrow(a))) {
      s <- as.numeric(a$seq[j])
      if (s > checked) return(bad(s, sprintf("the chain ends before anchor %.0f in %s: sealed rows were deleted", s, where), checked))
      got <- brass_query(sprintf("SELECT chain_hash FROM %s WHERE chain_seq = ?", tbl), list(s), pool = pool)$chain_hash
      if (!identical(got, a$hash[j])) return(bad(s, sprintf("row %.0f differs from anchor in %s: the chain was rewritten", s, where), checked))
    }
    NULL
  }
  if (isTRUE(anchors)) {
    r <- check_anchor(brass_query("SELECT seq, hash FROM brass_audit_anchor ORDER BY seq", pool = pool), "brass_audit_anchor")
    if (!is.null(r)) return(r)
  }
  if (!is.null(anchor_file)) {
    a <- utils::read.csv(anchor_file, header = FALSE, col.names = c("seq", "hash", "rows", "sealed_at"), colClasses = "character")
    r <- check_anchor(a, basename(anchor_file))
    if (!is.null(r)) return(r)
  }
  list(ok = TRUE, checked = checked, unsealed = unsealed, first_bad_seq = NA_real_, problem = NA_character_)
}

#' @rdname brass_audit_chain_setup
#' @return `brass_audit_seal_handler()`: a handler for [brass_job_worker()]
#'   or [brass_outbox_dispatch()] that seals, with `anchor_file` from the
#'   payload or `BRASSDB_AUDIT_ANCHOR_FILE`.
#' @export
brass_audit_seal_handler <- function(pool = "default") {
  force(pool)
  function(payload, event = NULL) {
    f <- payload$anchor_file %||% Sys.getenv("BRASSDB_AUDIT_ANCHOR_FILE")
    r <- brass_audit_seal(anchor_file = if (nzchar(f)) f else NULL, pool = pool)
    r[c("sealed", "head_seq")]
  }
}

# ---- internals ----

chain_select <- function(ctx, tbl, pool) {
  info <- if (ctx$engine == "postgres") {
    brass_query("SELECT column_name AS name, data_type AS type FROM information_schema.columns
                 WHERE table_schema = current_schema() AND table_name = ? ORDER BY column_name", list(tbl), pool = pool)
  } else {
    x <- brass_with_connection(function(con) DBI::dbGetQuery(con, sprintf("PRAGMA table_info(%s)", tbl)), pool = pool)
    x <- data.frame(name = x$name, type = x$type)
    x[order(x$name), , drop = FALSE]
  }
  info <- info[!info$name %in% c("chain_seq", "chain_hash"), , drop = FALSE]
  expr <- vapply(seq_len(nrow(info)), function(i) {
    n <- info$name[i]; q <- dq(n)
    if (n == "id") return(sprintf("%s AS id", q))
    if (ctx$engine == "postgres" && grepl("^timestamp", info$type[i]))
      sprintf("to_char(%s AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS.US') AS %s", q, q)
    else sprintf("CAST(%s AS TEXT) AS %s", q, q)
  }, "")
  # id also as text inside the hashed values
  paste(c(expr, sprintf("CAST(%s AS TEXT) AS brass_id_text", dq("id"))), collapse = ", ")
}

chain_hash <- function(prev, row) {
  row <- row[setdiff(names(row), "id")]
  # clinic_id came in 0.12.0: left out while empty, so rows sealed before the
  # column was added still verify
  if ("clinic_id" %in% names(row) && is.na(row[["clinic_id"]][[1]])) row <- row[setdiff(names(row), "clinic_id")]
  v <- vapply(row, function(x) if (is.na(x[[1]])) "\u2400" else as.character(x[[1]]), "")
  txt <- paste0(prev, "\n", paste(names(v), v, sep = "=", collapse = "\u001f"))
  as.character(openssl::sha256(enc2utf8(txt)))
}

ph <- function(ctx, i) if (ctx$engine == "postgres") paste0("$", i) else "?"
