#' Document store
#'
#' Files (scans, lab results, contracts) are kept outside the database in a
#' content-addressed store: each file is saved once under its SHA-256 hash,
#' and a row in `brass_documents` holds its metadata. The database row is the
#' record of the document; the file is never edited in place.
#'
#' `brass_document_put()` checks the file (size, and that its first bytes
#' match its extension), copies it into the store's `staging` folder, hashes
#' the copy, moves it to `objects/ab/cd/<hash>` and then inserts the metadata
#' row in a transaction. If the process dies between the move and the commit,
#' the file is left without a row: no document refers to it, and
#' [brass_document_reconcile()] removes it later. A document row therefore
#' always has its file, and every file matches its name.
#'
#' The store folder is `store`, or the option `brassdb.document_root`, or the
#' environment variable `BRASSDB_DOCUMENT_ROOT`. Create the table with
#' [brass_document_setup()] (or a migration).
#'
#' When the app has an audit table ([brass_audit_setup()]), every store,
#' read, delete and purge writes an audit row (`document_stored`,
#' `document_read`, `document_deleted`, `document_purged`, module
#' `documents`), and so does a refusal by the access rule
#' (`document_refused`, `success = FALSE`). Stores, deletes and purges are
#' audited in the same transaction as the change.
#'
#' @param file Path of the file to store.
#' @param original_name Name shown to users, `basename(file)` by default.
#' @param category Free label, such as `"equipment"` or `"lab_result"`.
#' @param owner_type,owner_id The record the document belongs to, such as
#'   `"employee"` and `12`.
#' @param max_bytes Largest accepted size, 20 MB by default (option
#'   `brassdb.document_max_bytes`).
#' @param types Accepted extensions; see [brass_document_types()].
#' @param store Store folder.
#' @param pool Pool name.
#' @return `brass_document_put()`: a one-row data frame with `id`, `sha256`,
#'   `size_bytes`, `mime_type` and `original_name`.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' store <- tempfile("store")
#' brass_document_setup()
#' f <- tempfile(fileext = ".txt"); writeLines("hello", f)
#' d <- brass_document_put(f, category = "note", store = store)
#' readLines(brass_document_get(d$id, store = store))
#' brass_document_reconcile(store = store)$summary
#' brass_close()
brass_document_put <- function(file, original_name = basename(file), category = NA_character_,
                               owner_type = NA_character_, owner_id = NA_character_,
                               max_bytes = getOption("brassdb.document_max_bytes", 20 * 1024^2),
                               types = brass_document_types()$extension, store = NULL, pool = "default") {
  ctx <- get_ctx(pool)
  root <- document_root(store)
  if (length(file) != 1 || !file.exists(file) || dir.exists(file))
    brass_abort(paste("File not found:", file), class = "brassdb_document")
  ext <- tolower(tools::file_ext(original_name))
  if (!nzchar(ext)) ext <- tolower(tools::file_ext(file))
  size <- file.size(file)
  if (is.na(size) || size == 0) brass_abort("The file is empty.", class = "brassdb_document")
  if (size > max_bytes)
    brass_abort(sprintf("The file is %.1f MB; the limit is %.1f MB.", size / 1024^2, max_bytes / 1024^2), class = "brassdb_document")
  mime <- document_check_type(file, ext, types)

  staged <- file.path(root, "staging", paste0(random_name(), ".part"))
  on.exit(if (file.exists(staged)) unlink(staged), add = TRUE)
  if (!file.copy(file, staged)) brass_abort("Could not copy the file into the store.", class = "brassdb_document")
  sha <- file_sha256(staged)
  size <- file.size(staged)
  if (size > max_bytes) brass_abort("The file changed while it was stored.", class = "brassdb_document")
  document_scan(staged, list(original_name = original_name, extension = ext, size_bytes = size, mime_type = mime, sha256 = sha))
  blob <- blob_path(root, sha)
  if (file.exists(blob) && identical(file_sha256(blob), sha)) {
    unlink(staged)
  } else {
    dir.create(dirname(blob), recursive = TRUE, showWarnings = FALSE)
    if (!file.rename(staged, blob)) {
      if (!file.copy(staged, blob, overwrite = TRUE)) brass_abort("Could not move the file into the store.", class = "brassdb_document")
    }
  }
  document_hook("after_blob", sha)

  id <- brass_transaction(function() {
    id <- brass_insert("brass_documents", list(
      sha256 = sha, size_bytes = as.numeric(size), mime_type = mime, extension = ext,
      original_name = enc2utf8(as.character(original_name)), category = as.character(category),
      owner_type = as.character(owner_type), owner_id = as.character(owner_id),
      clinic_id = brass_clinic_id(pool), created_at = utc_now(), created_by = brass_actor()$username %||% NA_character_),
      pool = pool)
    audit_if_present("document_stored", "documents", id, pool = pool,
                     new_value = list(name = enc2utf8(as.character(original_name)), bytes = as.numeric(size), sha256 = sha))
    document_hook("before_commit", sha)
    id
  }, pool = pool)
  data.frame(id = id, sha256 = sha, size_bytes = as.numeric(size), mime_type = mime,
             original_name = original_name, stringsAsFactors = FALSE)
}

#' @rdname brass_document_put
#' @param id Document id.
#' @param verify Check the file's hash before returning it.
#' @param dest Optional path to copy the file to, such as a 'shiny'
#'   `downloadHandler()`'s `file`.
#' @return `brass_document_get()`: the path of the stored file (or `dest`).
#'   Raises `brassdb_document_corrupt` if the file does not match its hash and
#'   `brassdb_document_missing` if it is gone.
#' @export
brass_document_get <- function(id, verify = TRUE, dest = NULL, store = NULL, pool = "default") {
  root <- document_root(store)
  d <- brass_document_info(id, pool = pool)
  if (!nrow(d) || !is.na(d$deleted_at)) brass_abort(paste("No document", id), class = "brassdb_document_missing")
  document_access(d, "read", pool = pool)
  blob <- blob_path(root, d$sha256)
  if (!file.exists(blob)) brass_abort(sprintf("The file of document %s is missing from the store.", id), class = "brassdb_document_missing")
  if (isTRUE(verify) && !identical(file_sha256(blob), d$sha256))
    brass_abort(sprintf("The file of document %s does not match its hash.", id), class = "brassdb_document_corrupt")
  if (!is.null(dest) && !file.copy(blob, dest, overwrite = TRUE)) brass_abort("Could not copy the document.", class = "brassdb_document")
  audit_if_present("document_read", "documents", d$id, pool = pool)
  if (is.null(dest)) blob else dest
}

#' @rdname brass_document_put
#' @return `brass_document_info()`: the metadata row (zero rows if unknown).
#' @export
brass_document_info <- function(id, pool = "default") {
  brass_query("SELECT * FROM brass_documents WHERE id = ?", list(as.numeric(id)), pool = pool)
}

#' @rdname brass_document_put
#' @param purge `FALSE` (default) marks the document deleted and keeps its
#'   file, as medical records are kept. `TRUE` removes the row, and the file
#'   when no other document uses it.
#' @return `brass_document_delete()`: `TRUE` if a document was deleted, invisibly.
#' @export
brass_document_delete <- function(id, purge = FALSE, store = NULL, pool = "default") {
  root <- document_root(store)
  d <- brass_document_info(id, pool = pool)
  if (!nrow(d)) return(invisible(FALSE))
  document_access(d, if (isTRUE(purge)) "purge" else "delete", pool = pool)
  if (!isTRUE(purge)) {
    n <- brass_transaction(function() {
      n <- brass_execute("UPDATE brass_documents SET deleted_at = ?, deleted_by = ? WHERE id = ? AND deleted_at IS NULL",
                         list(utc_now(), brass_actor()$username %||% NA_character_, as.numeric(id)), pool = pool)
      if (n > 0) audit_if_present("document_deleted", "documents", d$id, pool = pool)
      n
    }, pool = pool)
    return(invisible(n > 0))
  }
  brass_transaction(function() {
    brass_execute("DELETE FROM brass_documents WHERE id = ?", list(as.numeric(id)), pool = pool)
    audit_if_present("document_purged", "documents", d$id, pool = pool,
                     new_value = list(name = d$original_name, sha256 = d$sha256))
  }, pool = pool)
  # the file goes only after the row is gone for good, and only if unused
  # documents of another clinic may share the file: count across clinics
  left <- all_clinics(pool, function() brass_query("SELECT COUNT(*) AS n FROM brass_documents WHERE sha256 = ?", list(d$sha256), pool = pool)$n)
  if (left == 0) unlink(blob_path(root, d$sha256))
  invisible(TRUE)
}

#' Scan and access rules for documents
#'
#' Two functions an app or a platform sets once, at start-up, that every
#' document call then obeys.
#'
#' `scan(path, info)` runs on each upload after it is copied into the store's
#' staging folder and before it becomes a document. It returns `TRUE` for a
#' clean file, or `FALSE` or a text reason to refuse it. An error refuses the
#' file too: a scanner that cannot run must not let files through.
#' [brass_scan_clamav()] makes one from ClamAV.
#'
#' `access(doc, actor, action)` runs before [brass_document_get()] and
#' [brass_document_delete()]: `doc` is the document's row, `actor` the
#' current [brass_actor()] (or `NULL`), `action` is `"read"`, `"delete"` or
#' `"purge"`. It returns `TRUE` to allow. Clinic scoping still applies
#' first; this decides, for example, that only the treating doctor and the
#' medical records office open a lab result.
#'
#' @param scan,access Functions as above, or `NULL` for none.
#' @return The previous rules, invisibly, so a test can put them back.
#' @export
#' @examples
#' old <- brass_document_policy(
#'   access = function(doc, actor, action) action == "read" || identical(actor$username, "admin"))
#' brass_document_policy(old$scan, old$access)
brass_document_policy <- function(scan = NULL, access = NULL) {
  for (f in list(scan, access)) if (!is.null(f) && !is.function(f))
    brass_abort("`scan` and `access` must be functions or NULL.", class = "brassdb_config")
  old <- .brass$document_policy %||% list(scan = NULL, access = NULL)
  .brass$document_policy <- list(scan = scan, access = access)
  invisible(old)
}

#' Scan uploads with ClamAV
#'
#' Returns a `scan` function for [brass_document_policy()] that runs
#' `clamdscan` (the ClamAV daemon, fast) or `clamscan` on each upload. Exit
#' status 0 is clean, 1 is a virus (the file is refused with ClamAV's
#' finding), anything else is an error and refuses the file as well.
#'
#' @param command `"clamdscan"` (default; needs `clamav-daemon` running) or
#'   `"clamscan"`, or a full path.
#' @param args Extra arguments. `clamdscan` gets `--fdpass` so the daemon can
#'   read files it has no permission for.
#' @return A function `function(path, info)`.
#' @export
#' @examples
#' scan <- brass_scan_clamav()
#' is.function(scan)
#' # brass_document_policy(scan = scan) checks every stored document with ClamAV
brass_scan_clamav <- function(command = "clamdscan", args = NULL) {
  force(command)
  args <- args %||% c("--no-summary", if (grepl("clamdscan", command)) "--fdpass")
  function(path, info) {
    out <- suppressWarnings(system2(command, c(args, shQuote(path)), stdout = TRUE, stderr = TRUE))
    status <- attr(out, "status") %||% 0L
    if (status == 0L) return(TRUE)
    if (status == 1L) return(paste("virus found:", sub("^.*: ", "", paste(out, collapse = " "))))
    stop(sprintf("%s failed (status %s): %s", command, status, paste(out, collapse = " ")))
  }
}

#' Check the document store against its metadata
#'
#' Finds files with no document row (left by a failure between the file move
#' and the commit), rows whose file is missing, files that no longer match
#' their hash, and old staging files. With `fix = TRUE` it removes orphan and
#' staging files older than `grace_minutes` (younger ones may belong to an
#' upload still in progress). Missing and corrupt files are only reported:
#' restore them from a backup.
#'
#' @param verify Hash every file (reads the whole store).
#' @param fix Remove old orphan and staging files.
#' @param grace_minutes Age below which an orphan is left alone.
#' @param store Store folder.
#' @param pool Pool name.
#' @return A list: `summary` (a data frame of counts), `orphans`, `missing`
#'   (document ids), `corrupt` (document ids) and `removed` (paths).
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_document_setup()
#' store <- file.path(tempdir(), "documents")
#' f <- tempfile(fileext = ".txt")
#' writeLines("hello", f)
#' brass_document_put(f, category = "note", store = store)
#' brass_document_reconcile(store = store)
#' brass_close()
brass_document_reconcile <- function(verify = TRUE, fix = FALSE, grace_minutes = 60, store = NULL, pool = "default") {
  root <- document_root(store)
  # every clinic's documents: a file one clinic cannot see is not an orphan
  rows <- all_clinics(pool, function() brass_query("SELECT id, sha256 FROM brass_documents", pool = pool))
  files <- list.files(file.path(root, "objects"), recursive = TRUE, full.names = TRUE)
  names(files) <- basename(files)
  old <- function(p) as.numeric(difftime(Sys.time(), file.mtime(p), units = "mins")) > grace_minutes
  orphans <- files[!names(files) %in% rows$sha256]
  missing <- rows$id[!rows$sha256 %in% names(files)]
  corrupt <- integer()
  if (isTRUE(verify)) {
    have <- files[names(files) %in% rows$sha256]
    bad <- names(have)[vapply(have, function(p) !identical(file_sha256(p), basename(p)), logical(1))]
    corrupt <- rows$id[rows$sha256 %in% bad]
  }
  staging <- list.files(file.path(root, "staging"), full.names = TRUE)
  removed <- character()
  if (isTRUE(fix)) {
    gone <- c(orphans[old(orphans)], staging[old(staging)])
    unlink(gone)
    removed <- unname(gone)
  }
  summary <- data.frame(documents = nrow(rows), files = length(files), orphans = length(orphans),
                        missing = length(missing), corrupt = length(corrupt), staging = length(staging),
                        removed = length(removed))
  list(summary = summary, orphans = unname(orphans), missing = missing, corrupt = corrupt, removed = removed)
}

#' Create the document table
#'
#' @param pool Pool name.
#' @return `TRUE`, invisibly.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_document_setup()
#' brass_query("SELECT COUNT(*) AS n FROM brass_documents")
#' brass_close()
brass_document_setup <- function(pool = "default") {
  ctx <- get_ctx(pool)
  id <- if (ctx$engine == "sqlite") "id INTEGER PRIMARY KEY AUTOINCREMENT" else "id bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY"
  big <- if (ctx$engine == "sqlite") "INTEGER" else "bigint"
  brass_execute(paste0("CREATE TABLE IF NOT EXISTS brass_documents (", id, ",
      sha256 TEXT NOT NULL, size_bytes ", big, " NOT NULL, mime_type TEXT NOT NULL, extension TEXT,
      original_name TEXT, category TEXT, owner_type TEXT, owner_id TEXT, clinic_id INTEGER,
      created_at TEXT NOT NULL, created_by TEXT, deleted_at TEXT, deleted_by TEXT)"), pool = pool)
  brass_execute("CREATE INDEX IF NOT EXISTS idx_brass_documents_sha ON brass_documents (sha256)", pool = pool)
  brass_execute("CREATE INDEX IF NOT EXISTS idx_brass_documents_owner ON brass_documents (owner_type, owner_id)", pool = pool)
  invisible(TRUE)
}

#' File types the document store accepts
#'
#' Each extension is accepted only when the file's first bytes match it, so a
#' program renamed `.pdf` is refused.
#'
#' @return A data frame: `extension`, `mime_type`.
#' @export
#' @examples
#' brass_document_types()
brass_document_types <- function() {
  data.frame(extension = names(doc_types), mime_type = vapply(doc_types, `[[`, "", "mime"), row.names = NULL)
}

# ---- internals ----

hex <- function(x) as.raw(strtoi(strsplit(x, " ")[[1]], 16L))
starts <- function(b, sig, at = 0L) length(b) >= at + length(sig) && identical(b[at + seq_along(sig)], sig)
zip_sig <- hex("50 4B 03 04")
ole_sig <- hex("D0 CF 11 E0 A1 B1 1A E1")
is_text <- function(b) !any(b == as.raw(0))
doc_types <- list(
  pdf  = list(mime = "application/pdf", ok = function(b) starts(b, charToRaw("%PDF-"))),
  png  = list(mime = "image/png", ok = function(b) starts(b, hex("89 50 4E 47 0D 0A 1A 0A"))),
  jpg  = list(mime = "image/jpeg", ok = function(b) starts(b, hex("FF D8 FF"))),
  jpeg = list(mime = "image/jpeg", ok = function(b) starts(b, hex("FF D8 FF"))),
  gif  = list(mime = "image/gif", ok = function(b) starts(b, charToRaw("GIF87a")) || starts(b, charToRaw("GIF89a"))),
  webp = list(mime = "image/webp", ok = function(b) starts(b, charToRaw("RIFF")) && starts(b, charToRaw("WEBP"), 8L)),
  tif  = list(mime = "image/tiff", ok = function(b) starts(b, hex("49 49 2A 00")) || starts(b, hex("4D 4D 00 2A"))),
  tiff = list(mime = "image/tiff", ok = function(b) starts(b, hex("49 49 2A 00")) || starts(b, hex("4D 4D 00 2A"))),
  dcm  = list(mime = "application/dicom", ok = function(b) starts(b, charToRaw("DICM"), 128L)),
  docx = list(mime = "application/vnd.openxmlformats-officedocument.wordprocessingml.document", ok = function(b) starts(b, zip_sig)),
  xlsx = list(mime = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", ok = function(b) starts(b, zip_sig)),
  pptx = list(mime = "application/vnd.openxmlformats-officedocument.presentationml.presentation", ok = function(b) starts(b, zip_sig)),
  odt  = list(mime = "application/vnd.oasis.opendocument.text", ok = function(b) starts(b, zip_sig)),
  ods  = list(mime = "application/vnd.oasis.opendocument.spreadsheet", ok = function(b) starts(b, zip_sig)),
  doc  = list(mime = "application/msword", ok = function(b) starts(b, ole_sig)),
  xls  = list(mime = "application/vnd.ms-excel", ok = function(b) starts(b, ole_sig)),
  txt  = list(mime = "text/plain", ok = is_text),
  csv  = list(mime = "text/csv", ok = is_text),
  parquet = list(mime = "application/vnd.apache.parquet", ok = function(b) starts(b, charToRaw("PAR1")))
)

document_check_type <- function(file, ext, types) {
  if (!ext %in% tolower(types) || is.null(doc_types[[ext]]))
    brass_abort(sprintf("Files of type '.%s' are not accepted.", ext), class = "brassdb_document_type")
  b <- readBin(file, "raw", 8192L)
  if (!doc_types[[ext]]$ok(b))
    brass_abort(sprintf("The file's content is not a .%s file.", ext), class = "brassdb_document_type")
  doc_types[[ext]]$mime
}

document_root <- function(store = NULL) {
  root <- store %||% getOption("brassdb.document_root") %||% env_or_null("BRASSDB_DOCUMENT_ROOT")
  if (is.null(root) || !nzchar(root))
    brass_abort("No document store: give `store`, or set option brassdb.document_root or BRASSDB_DOCUMENT_ROOT.", class = "brassdb_config")
  for (d in file.path(root, c("objects", "staging"))) dir.create(d, recursive = TRUE, showWarnings = FALSE)
  normalizePath(root, winslash = "/", mustWork = TRUE)
}

blob_path <- function(root, sha) file.path(root, "objects", substr(sha, 1, 2), substr(sha, 3, 4), sha)

file_sha256 <- function(path) {
  con <- file(path, "rb")
  on.exit(close(con))
  as.vector(as.character(openssl::sha256(con)))
}

random_name <- function() paste(as.character(openssl::rand_bytes(12)), collapse = "")

utc_now <- function() format(Sys.time(), "%Y-%m-%d %H:%M:%S", tz = "UTC")

# test seam: options(brassdb.document_hook = function(stage, sha) ...)
document_scan <- function(path, info) {
  f <- .brass$document_policy$scan
  if (is.null(f)) return(invisible(TRUE))
  r <- tryCatch(f(path, info), error = function(e) paste("the scanner failed:", conditionMessage(e)))
  if (isTRUE(r)) return(invisible(TRUE))
  why <- if (is.character(r) && length(r) == 1) r else "refused by the scan rule"
  brass_abort(sprintf("The file '%s' was refused: %s", info$original_name, why), class = "brassdb_document_rejected")
}

document_access <- function(doc, action, pool = "default") {
  f <- .brass$document_policy$access
  if (is.null(f)) return(invisible(TRUE))
  ok <- tryCatch(isTRUE(f(as.list(doc[1, , drop = FALSE]), brass_actor(), action)), error = function(e) FALSE)
  if (!ok) audit_if_present("document_refused", "documents", doc$id[1], success = FALSE,
                            new_value = list(action = action), pool = pool)
  if (!ok) brass_abort(sprintf("%s may not %s document %s.", brass_actor()$username %||% "This user", action, doc$id[1]),
                       class = "brassdb_document_forbidden")
  invisible(TRUE)
}

document_hook <- function(stage, sha) {
  h <- getOption("brassdb.document_hook")
  if (is.function(h)) h(stage, sha)
  invisible()
}
