# Apply the app's migrations as the owner login (BRASSDB_PG_USER/PASSWORD of
# the owner, passed by install.sh / upgrade.sh), then run the doctor.
suppressPackageStartupMessages(library(BrassDB))
args <- commandArgs(trailingOnly = TRUE)
dir <- if (length(args)) args[1] else "app/migrations"
brass_pool(brass_config(application_name = "{{app}}/migrate"))
if (dir.exists(dir)) print(brass_migrate(dir)) else message("No migrations folder: ", dir)
brass_close()
