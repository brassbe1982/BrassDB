# Who is using {{title}}, and what they may open.
#
# With BrassDB.enterprise (made with enterprise = TRUE): a real sign-in with
# users, roles, permissions, password rules, authenticator codes for the roles
# that need them, a session that survives a page reload, and the
# administration screens (users, audit log, retention, operations cockpit).
# The first administrator is made on the server with `Rscript admin.R
# <user name>`.
#
# Without it: a reverse proxy that signs people in may pass the user name in
# a header named by PLATFORM_TRUSTED_USER_HEADER (for example
# HTTP_X_REMOTE_USER); only that proxy must be able to reach the app. With no
# such header the platform opens only on a developer's machine (SQLite): on a
# server (PostgreSQL) it refuses everyone.
platform_enterprise <- {{enterprise}}
if (platform_enterprise && !requireNamespace("BrassDB.enterprise", quietly = TRUE))
  stop("{{title}} signs in with BrassDB.enterprise, which is not installed. Install it, or make the platform again with enterprise = FALSE.")

# Sign-in rules (NIST SP 800-63B): 12 characters at least, no common or
# reused passwords, a lock after 5 failures. Roles in PLATFORM_MFA_ROLES
# (comma-separated; "admin" unless set) also need an authenticator code, set
# up at their first sign-in.
if (platform_enterprise)
  BrassDB.enterprise::brass_access_policy(mfa_roles = trimws(strsplit(Sys.getenv("PLATFORM_MFA_ROLES", "admin"), ",")[[1]]))

# Permissions the platform's screens use. Roles get them in
# migrations/0006_enterprise.R and on the Users screen.
platform_permissions <- c(
  users = "users.manage", audit = "audit.read", audit_export = "audit.export",
  retention = "retention.read", retention_manage = "retention.manage",
  cockpit = "cockpit.view", cockpit_act = "cockpit.act"
)

# The signed-in user (`user`, a reactive: NULL until someone has signed in)
# and `sign_out()`.
platform_sign_in <- function(session, lang) {
  if (platform_enterprise) {
    # remember = TRUE keeps the session across a reload (HttpOnly cookie)
    login <- BrassDB.enterprise::brass_login_server("login", issuer = "{{title}}", lang = lang)
    return(list(user = login$user, sign_out = login$logout))
  }
  u <- platform_user(session)
  list(user = shiny::reactive(u), sign_out = function() session$reload())
}

# Without BrassDB.enterprise: the trusted proxy's header, or the developer.
platform_user <- function(session) {
  header <- Sys.getenv("PLATFORM_TRUSTED_USER_HEADER")
  if (nzchar(header)) {
    key <- toupper(gsub("-", "_", header))
    if (!startsWith(key, "HTTP_")) key <- paste0("HTTP_", key)      # "X-Remote-User" or "HTTP_X_REMOTE_USER"
    name <- tryCatch(session$request[[key]], error = function(e) NULL)
    if (is.null(name) || !nzchar(name)) return(NULL)
    return(list(username = name, roles = "staff"))
  }
  if (identical(Sys.getenv("BRASSDB_ENGINE"), "postgres")) return(NULL)   # a server: never trust whoever opens the page
  list(username = session$user %||% Sys.getenv("USER", "dev"), roles = "staff")
}

# May the user open this screen? Without BrassDB.enterprise only the
# platform's own screens exist.
platform_can <- function(user, permission) {
  if (!platform_enterprise || is.null(user)) return(FALSE)
  BrassDB.enterprise::brass_can(user, permission)
}

# The administration screens, shown to those who hold their permission.
platform_admin_panels <- function(lang) {
  if (!platform_enterprise) return(NULL)
  list(
    nav_panel(tr("nav_users", lang), BrassDB.enterprise::brass_access_admin_ui("users"), value = "users", icon = platform_icon("people")),
    nav_panel(tr("nav_audit", lang), BrassDB.enterprise::brass_audit_viewer_ui("audit"), value = "audit", icon = platform_icon("journal-check")),
    nav_panel(tr("nav_retention", lang), BrassDB.enterprise::brass_retention_ui("retention"), value = "retention", icon = platform_icon("archive")),
    nav_panel(tr("nav_cockpit", lang), BrassDB.enterprise::brass_cockpit_ui("cockpit"), value = "cockpit", icon = platform_icon("speedometer2"))
  )
}

platform_admin_servers <- function(user, lang, session) {
  if (!platform_enterprise) return(invisible())
  u <- user()
  shown <- c(users = platform_can(u, platform_permissions[["users"]]), audit = platform_can(u, platform_permissions[["audit"]]),
             retention = platform_can(u, platform_permissions[["retention"]]), cockpit = platform_can(u, platform_permissions[["cockpit"]]))
  for (p in names(shown)[!shown]) try(bslib::nav_hide("nav", p, session = session), silent = TRUE)
  BrassDB.enterprise::brass_access_admin_server("users", user, lang = lang)
  key <- Sys.getenv("PLATFORM_AUDIT_SIGNING_KEY")   # Ed25519 key file: signed audit exports (BrassDB.enterprise::brass_signing_keygen())
  BrassDB.enterprise::brass_audit_viewer_server("audit", user, private_key = if (nzchar(key)) key, lang = lang)
  BrassDB.enterprise::brass_retention_server("retention", user, lang = lang)
  BrassDB.enterprise::brass_cockpit_server("cockpit", lang = lang,
    allow = function(session) platform_can(shiny::isolate(user()), platform_permissions[["cockpit"]]),
    allow_actions = function(session) platform_can(shiny::isolate(user()), platform_permissions[["cockpit_act"]]),
    operator = function(session) shiny::isolate(user())$username,
    app = if (!is.null(platform_processes())) "{{name}}", app_processes = platform_processes())
  invisible()
}

# App processes the pack runs (it sets BRASS_APP_PROCESSES); on a developer's
# machine none are expected and their heartbeats are not checked.
platform_processes <- function() { n <- Sys.getenv("BRASS_APP_PROCESSES"); if (nzchar(n)) as.integer(n) }

# Document access rule: the author, and anyone with the "records" role, may
# read; only the author may delete. Adapt to the platform.
platform_document_access <- function(doc, actor, action) {
  if (is.null(actor)) return(FALSE)
  if (identical(actor$username, doc$created_by)) return(TRUE)
  action == "read" && "records" %in% actor$roles
}
