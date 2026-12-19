# Database start-up for {{title}}. Everything comes from environment
# variables, so the same code runs on a laptop (SQLite) and on the server
# (PostgreSQL, set by the pack's env file):
#   BRASSDB_ENGINE=postgres, BRASSDB_PG_HOST/_DB/_USER/_PASSWORD, BRASSDB_POOL_MAX,
#   BRASSDB_CLINIC_ID, BRASSDB_DOCUMENT_ROOT, BRASSDB_ANALYTICS_DIR.
platform_start <- function() {
  if ("default" %in% brass_pools()) return(invisible())
  dev <- !nzchar(Sys.getenv("BRASSDB_ENGINE"))
  cfg <- if (dev) {
    dir.create("data", showWarnings = FALSE)
    brass_config("sqlite", path = "data/{{name}}.db", application_name = "{{name}}")
  } else {
    brass_config(application_name = "{{name}}")
  }
  # interactive pool plus a small report pool, so a report never takes the
  # connections that payments and searches need
  per <- as.integer(Sys.getenv("BRASSDB_POOL_MAX", "6"))
  brass_workload_pools(cfg, budgets = c(interactive = per, report = max(1L, per %/% 3L)))
  shiny::onStop(function() brass_close(NULL))
  if (dev) {
    # on a server, migrations run once from the pack's install and upgrade scripts
    brass_migrate("migrations")
    if (!nzchar(Sys.getenv("BRASSDB_DOCUMENT_ROOT"))) options(brassdb.document_root = file.path(getwd(), "data", "documents"))
  }
  # documents: refuse viruses on the server (ClamAV), and decide who opens what
  if (nzchar(Sys.which("clamdscan")) && !dev) brass_document_policy(scan = brass_scan_clamav(), access = platform_document_access)
  else brass_document_policy(access = platform_document_access)
  # analytics extracts, if DuckDB is installed
  if (requireNamespace("duckdb", quietly = TRUE)) {
    dir <- Sys.getenv("BRASSDB_ANALYTICS_DIR", file.path(getwd(), "data", "extracts"))
    brass_analytics_setup(dir, tables = list(notes = list(key = "id", updated = "updated_at")), threads = 1)
  }
  invisible()
}

# Who is using the app. Replace with your authentication (shinymanager,
# a reverse proxy header, Posit Connect's session$user).
platform_user <- function(session) {
  list(username = session$user %||% Sys.getenv("USER", "dev"), roles = "staff")
}

# Document access rule: the author, and anyone with the "records" role, may
# read; only the author may delete. Adapt to the platform.
platform_document_access <- function(doc, actor, action) {
  if (is.null(actor)) return(FALSE)
  if (identical(actor$username, doc$created_by)) return(TRUE)
  action == "read" && "records" %in% actor$roles
}

`%||%` <- function(a, b) if (is.null(a)) b else a
