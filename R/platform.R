#' Start a new BRASS platform on BrassDB
#'
#' Writes a working Shiny platform that already has what CAIMS needed months
#' to build: pools with a report budget, migrations, an audit log with a hash
#' chain, documents with an access rule and virus scanning, background jobs
#' and exports, outbox events, live screens, DuckDB analytics, clinic scoping
#' on PostgreSQL, a worker, tests, and the script that builds its install
#' pack. A small `notes` example shows each part in use; replace it with the
#' platform's own tables and modules.
#'
#' It runs at once on SQLite (`shiny::runApp(path)`), and on PostgreSQL when
#' the `BRASSDB_*` variables are set, as they are in a pack.
#'
#' @param path Folder to create. Must not exist, or be empty.
#' @param name Short lower-case name (letters, digits, `_`), used for the
#'   database, logins and services.
#' @param title Name shown to users.
#' @param clinics Scope the platform's tables by clinic on PostgreSQL.
#' @param processes App processes in the pack.
#' @return The path, invisibly.
#' @export
#' @examples
#' p <- brass_new_platform(file.path(tempdir(), "pharmacie"), "pharmacie", "Pharmacie")
#' list.files(p, recursive = TRUE)
brass_new_platform <- function(path, name, title = name, clinics = TRUE, processes = 3L) {
  if (!grepl("^[a-z][a-z0-9_]{1,30}$", name)) brass_abort("`name` must be a short lower-case name (letters, digits, _).", class = "brassdb_config")
  if (dir.exists(path) && length(list.files(path, all.files = TRUE, no.. = TRUE)))
    brass_abort(paste("Folder is not empty:", path), class = "brassdb_config")
  tpl <- system.file("platform", package = "BrassDB")
  if (!nzchar(tpl)) brass_abort("Platform templates not found in the BrassDB installation.", class = "brassdb_config")
  files <- list.files(tpl, recursive = TRUE, all.files = TRUE)
  vars <- list(
    name = name, title = gsub("[\r\n\"]", "", title), processes = as.integer(processes),
    brassdb_version = as.character(utils::packageVersion("BrassDB")),
    clinic_env = if (isTRUE(clinics)) '\n                   # the clinic this server serves (row-level security needs one)\n                   extra_env = c(BRASSDB_CLINIC_ID = Sys.getenv("PACK_CLINIC_ID", "1")),' else "",
    scope_line = if (isTRUE(clinics)) 'if (brass_engine(pool) == "postgres") brass_clinic_scope("notes", pool = pool)'
                 else "# no clinic scoping (made with clinics = FALSE)")
  dir.create(path, recursive = TRUE, showWarnings = FALSE)
  for (f in files) {
    to <- file.path(path, switch(f, gitignore = ".gitignore", Renviron.example = ".Renviron.example", f))
    dir.create(dirname(to), recursive = TRUE, showWarnings = FALSE)
    txt <- readLines(file.path(tpl, f), warn = FALSE, encoding = "UTF-8")
    for (k in names(vars)) txt <- gsub(paste0("{{", k, "}}"), as.character(vars[[k]]), txt, fixed = TRUE)
    writeLines(enc2utf8(txt), to, useBytes = TRUE)
  }
  invisible(normalizePath(path))
}
