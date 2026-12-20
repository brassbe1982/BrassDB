# Starts {{title}} for the all-pages checks (checks/run_checks.R) on a
# throwaway SQLite database with a few example rows. It never opens the
# development or live data. `port` is given by the caller.
if (!exists("port")) port <- as.integer(Sys.getenv("CHECK_PORT", "8080"))
suppressPackageStartupMessages(library(BrassDB))
tmp <- tempfile("check-"); dir.create(tmp)
Sys.setenv(BRASSDB_ENGINE = "sqlite", BRASSDB_PATH = file.path(tmp, "check.db"),
           BRASSDB_DOCUMENT_ROOT = file.path(tmp, "documents"), BRASSDB_ANALYTICS_DIR = file.path(tmp, "extracts"))
brass_pool(brass_config())
brass_migrate("migrations")
source("R/svc_notes.R")
for (txt in c("Première note d'exemple", "Second example note"))
  notes_add(list(username = "check", roles = "staff"), txt)
brass_close()
# When the platform has a sign-in: create a full-access test account here and
# write its name and password on two lines in checks/.login (git-ignored).
shiny::runApp(".", port = port, launch.browser = FALSE)
