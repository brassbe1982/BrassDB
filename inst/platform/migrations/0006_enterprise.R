# BrassDB.enterprise: users, roles and sessions; the operations history and
# alerts behind the cockpit; retention rules and legal holds; indexes for
# audit searches. On PostgreSQL the app's login (<app>_app) gets the rights
# it needs on these tables and nothing more. Without BrassDB.enterprise
# installed this migration does nothing.
if (requireNamespace("BrassDB.enterprise", quietly = TRUE)) {
  me <- if (brass_engine(pool) == "postgres") brass_query("SELECT current_user AS u", pool = pool)$u else ""
  app <- if (grepl("_owner$", me)) sub("_owner$", "_app", me)
  if (!is.null(app) && !nrow(brass_query("SELECT 1 FROM pg_roles WHERE rolname = ?", list(app), pool = pool))) app <- NULL
  BrassDB.enterprise::brass_access_setup(app_role = app, pool = pool)
  BrassDB.enterprise::brass_ops_setup(app_role = app, pool = pool)
  BrassDB.enterprise::brass_retention_setup(app_role = app, pool = pool)   # brass_documents comes from 0001
  BrassDB.enterprise::brass_audit_search_setup(pool = pool)
  # the platform's roles; adapt them on the Users screen. "admin" (every
  # permission) is made by brass_access_setup().
  roles <- list(
    staff = list(c("notes.*", "reports.*"), "Everyday work"),
    records = list(c("notes.*", "reports.*", "documents.read"), "Reads every document"),
    auditor = list(c("audit.read", "audit.export"), "Reads and exports the audit log"),
    dpo = list(c("retention.*", "audit.read"), "Retention rules and legal holds"),
    operator = list(c("cockpit.view", "cockpit.act"), "Runs the platform: cockpit and its actions"))
  have <- brass_query("SELECT name FROM brass_roles", pool = pool)$name
  for (r in setdiff(names(roles), have))
    BrassDB.enterprise::brass_role_set(r, roles[[r]][[1]], description = roles[[r]][[2]], by = "migration", pool = pool)
}
