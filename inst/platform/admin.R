# Administration of {{title}} from the server's command line (BrassDB.enterprise).
#
#   Rscript admin.R create-admin <user name>   the first administrator; prints a
#                                              temporary password, changed at first sign-in
#   Rscript admin.R unlock <user name>         lift a lock after too many failed sign-ins
#   Rscript admin.R secret-key                 a new key for BRASSDB_SECRET_KEY
#
# In a Docker pack, from the pack folder:
#   sudo docker compose -f docker/compose.yaml --env-file docker/.env run --rm --no-deps migrate \
#     Rscript app/admin.R create-admin <user name>
# In a systemd pack:
#   sudo bash -c 'set -a; . /etc/{{name}}/{{name}}.env; cd /srv/{{name}}/current &&
#     R_LIBS_SITE=/srv/{{name}}/library runuser -u {{name}} -- Rscript app/admin.R create-admin <user name>'

suppressPackageStartupMessages(library(BrassDB))
if (!requireNamespace("BrassDB.enterprise", quietly = TRUE)) stop("admin.R needs BrassDB.enterprise.")
me <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE))
if (length(me)) setwd(dirname(normalizePath(me[1])))
args <- commandArgs(trailingOnly = TRUE)
what <- if (length(args)) args[1] else ""
if (what == "secret-key") { cat(BrassDB.enterprise::brass_secret_keygen(), "\n"); quit(save = "no") }
dev <- !nzchar(Sys.getenv("BRASSDB_ENGINE"))
brass_pool(if (dev) brass_config("sqlite", path = "data/{{name}}.db") else brass_config(application_name = "{{name}}/admin"))
who <- if (length(args) > 1) args[2] else stop("Give the user name: Rscript admin.R ", what, " <user name>")
switch(what,
  "create-admin" = {
    u <- BrassDB.enterprise::brass_user_create(who, roles = "admin", by = "admin.R")
    cat("Administrator", u$username, "created. Temporary password:", u$temporary_password, "\n",
        "Give it in person; it must be changed at the first sign-in.\n")
  },
  "unlock" = { BrassDB.enterprise::brass_user_update(who, unlock = TRUE, by = "admin.R"); cat(who, "unlocked.\n") },
  stop("Unknown command: ", what, ". Use create-admin, unlock or secret-key."))
brass_close()
