# The record of what the assistant ("Ask the data") runs. On PostgreSQL also
# a role that can only read the assistant's tables; every generated
# statement runs under it (BrassDB::brass_chat_setup()). The pack's roles
# script creates <app>_ask and gives it to <app>_app; a login that may create
# roles makes it here when it is missing.
me <- if (brass_engine(pool) == "postgres") brass_query("SELECT current_user AS u", pool = pool)$u else ""
role <- if (grepl("_owner$", me)) sub("_owner$", "_ask", me)
if (!is.null(role)) {
  have <- nrow(brass_query("SELECT 1 FROM pg_roles WHERE rolname = ?", list(role), pool = pool)) > 0
  can <- isTRUE(brass_query("SELECT rolcreaterole OR rolsuper AS c FROM pg_roles WHERE rolname = current_user", pool = pool)$c)
  if (!have && !can) {
    message("Assistant: role ", role, " is missing; the assistant runs without it until the administrator creates it ",
            "(CREATE ROLE ", role, " NOLOGIN; GRANT ", role, " TO ", sub("_owner$", "_app", me), ";) and migrations run again.")
    role <- NULL
  }
}
brass_chat_setup(tables = "notes", role = role, pool = pool)
if (brass_engine(pool) == "postgres" && grepl("_owner$", me)) {
  app <- sub("_owner$", "_app", me)
  if (nrow(brass_query("SELECT 1 FROM pg_roles WHERE rolname = ?", list(app), pool = pool))) {
    # the roles script normally did this; a login that administers the role may do it here
    if (!is.null(role) && !isTRUE(brass_query("SELECT pg_has_role(?, ?, 'MEMBER') AS m", list(app, role), pool = pool)$m) &&
        isTRUE(brass_query("SELECT pg_has_role(current_user, ?, 'MEMBER WITH ADMIN OPTION') AS a", list(role), pool = pool)$a))
      brass_execute(sprintf('GRANT "%s" TO "%s"', role, app), pool = pool)
    brass_execute(sprintf('GRANT INSERT, SELECT ON brass_chat_log TO "%s"', app), pool = pool)
  }
}
