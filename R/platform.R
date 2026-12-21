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
#' The interface follows the BRASS engineering standard: the frontier theme
#' from a `_brand.yml`, the app shell with dark mode, a strict content
#' security policy, a stylesheet compiled at build time, French and English
#' from one text table, times stored in UTC, the page built once per language
#' and served from memory, and modules kept apart from the services that hold
#' the rules and the SQL. The theme needs BRASS's bslib frontier build; with
#' bslib from CRAN the platform opens as a plain Bootstrap 5 navbar page.
#'
#' It runs at once on SQLite (`shiny::runApp(path)`), and on PostgreSQL when
#' the `BRASSDB_*` variables are set, as they are in a pack. With
#' BrassDB.enterprise, make the first administrator with `Rscript admin.R
#' create-admin <name>` in the platform's folder.
#'
#' @param path Folder to create. Must not exist, or be empty.
#' @param name Short lower-case name (letters, digits, `_`), used for the
#'   database, logins and services.
#' @param title Name shown to users.
#' @param clinics Scope the platform's tables by clinic on PostgreSQL.
#' @param processes App processes in the pack.
#' @param enterprise Sign in with BrassDB.enterprise: users, roles,
#'   permissions, authenticator codes, a session kept across a page reload,
#'   the administration screens (users, audit log, retention) and the
#'   operations cockpit, fed by the worker. `NA` (the default) when it is
#'   installed. Without it, the platform trusts a reverse proxy's header
#'   (`PLATFORM_TRUSTED_USER_HEADER`) or opens only on a developer's machine.
#' @param frontier With BRASS's bslib frontier build installed: also write the
#'   `checks/` folder and compile the theme's stylesheet into
#'   `bslib-precompiled/` (a few seconds). `FALSE` skips both.
#' @return The path, invisibly.
#' @export
#' @examples
#' p <- brass_new_platform(file.path(tempdir(), "pharmacie"), "pharmacie", "Pharmacie",
#'                         frontier = FALSE)
#' list.files(p, recursive = TRUE)
brass_new_platform <- function(path, name, title = name, clinics = TRUE, processes = 3L, enterprise = NA, frontier = TRUE) {
  # installed? (BrassDB.enterprise is a separate, proprietary package, not a dependency)
  if (is.na(enterprise)) enterprise <- nzchar(system.file(package = "BrassDB.enterprise"))
  if (!grepl("^[a-z][a-z0-9_]{1,30}$", name)) brass_abort("`name` must be a short lower-case name (letters, digits, _).", class = "brassdb_config")
  if (dir.exists(path) && length(list.files(path, all.files = TRUE, no.. = TRUE)))
    brass_abort(paste("Folder is not empty:", path), class = "brassdb_config")
  tpl <- system.file("platform", package = "BrassDB")
  if (!nzchar(tpl)) brass_abort("Platform templates not found in the BrassDB installation.", class = "brassdb_config")
  files <- list.files(tpl, recursive = TRUE, all.files = TRUE)
  vars <- list(
    name = name, title = gsub("[\r\n\"]", "", title), processes = as.integer(processes),
    brassdb_version = as.character(utils::packageVersion("BrassDB")),
    enterprise = if (isTRUE(enterprise)) "TRUE" else "FALSE",
    clinic_env = if (isTRUE(clinics)) '\n                   # the clinic this server serves (row-level security needs one)\n                   extra_env = c(BRASSDB_CLINIC_ID = Sys.getenv("PACK_CLINIC_ID", "1")),' else "",
    scope_line = if (isTRUE(clinics)) 'if (brass_engine(pool) == "postgres") {\n  brass_clinic_scope("notes", pool = pool)\n  brass_core_scope(pool = pool)\n}'
                 else "# no clinic scoping (made with clinics = FALSE)")
  dir.create(path, recursive = TRUE, showWarnings = FALSE)
  for (f in files) {
    to <- file.path(path, switch(f, gitignore = ".gitignore", Renviron.example = ".Renviron.example", f))
    dir.create(dirname(to), recursive = TRUE, showWarnings = FALSE)
    txt <- readLines(file.path(tpl, f), warn = FALSE, encoding = "UTF-8")
    for (k in names(vars)) txt <- gsub(paste0("{{", k, "}}"), as.character(vars[[k]]), txt, fixed = TRUE)
    con <- base::file(to, open = "wb")   # LF on every platform
    writeLines(enc2utf8(txt), con, sep = "\n", useBytes = TRUE)
    close(con)
  }
  if (isTRUE(frontier)) platform_frontier_files(path)
  invisible(normalizePath(path))
}

# With BRASS's bslib frontier build installed: write its checks folder
# (accessibility sweep, secrets guard) and compile the stylesheet, in a fresh
# R process so the session's options and loaded packages do not matter.
platform_frontier_files <- function(path) {
  has <- function(f) tryCatch(exists(f, envir = asNamespace("bslib"), inherits = FALSE), error = function(e) FALSE)
  if (!has("bs_theme_frontier") || !has("bs_theme_precompile")) {
    message("bslib here is not BRASS's frontier build: the platform will open as a plain navbar page. ",
            "Install the frontier build, then run bslib::use_frontier_checks() and `Rscript precompile.R` in ", path, ".")
    return(invisible(FALSE))
  }
  if (has("use_frontier_checks")) tryCatch(suppressMessages(utils::getFromNamespace("use_frontier_checks", "bslib")(path)),
                                           error = function(e) message("checks/ not written: ", conditionMessage(e)))
  rscript <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
  old <- setwd(path); on.exit(setwd(old), add = TRUE)
  out <- suppressWarnings(system2(rscript, c("--no-init-file", "precompile.R"), stdout = TRUE, stderr = TRUE))
  if (!length(list.files("bslib-precompiled", "\\.min\\.css$")))
    message("The stylesheet was not compiled; run `Rscript precompile.R` in ", path, ":\n", paste(utils::tail(out, 5), collapse = "\n"))
  invisible(TRUE)
}
