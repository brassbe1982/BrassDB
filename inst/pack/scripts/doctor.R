# Post-install check. Exit status 1 when any check fails.
suppressPackageStartupMessages(library(BrassDB))
brass_pool(brass_config(pool_min = 0, pool_max = 2, application_name = "{{app}}/doctor"))
procs <- as.integer(Sys.getenv("BRASS_APP_PROCESSES", "{{processes}}"))
mig <- if (dir.exists("app/migrations")) "app/migrations" else NULL
store <- Sys.getenv("BRASSDB_DOCUMENT_ROOT", "")
bdir <- Sys.getenv("BRASS_BACKUP_DIR", "")
d <- brass_doctor(migrations = mig, app = "{{app}}", app_processes = procs,
                  backup_dir = if (nzchar(bdir) && dir.exists(bdir)) bdir else NULL,
                  document_store = if (nzchar(store) && dir.exists(store)) store else NULL)
print(d)
brass_close(NULL)
quit(status = if (any(d$status == "fail")) 1L else 0L)
