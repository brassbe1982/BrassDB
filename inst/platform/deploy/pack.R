# Build the install pack of {{title}} for a server (needs internet once, for CRAN):
#   Rscript deploy/pack.R <version> [local package tarballs...]
# Writes ../{{name}}-<version>/ with Docker Compose and systemd targets.
#
# Packages that are not on CRAN ship as source tarballs: BrassDB, BRASS's
# bslib frontier build, BrassDB.enterprise when the platform uses it. Give
# them here, or once for the machine in BRASSDB_LOCAL_PACKAGES (files or
# folders, separated by ";"). brass_pack() stops if the platform uses the
# frontier build and its tarball is missing: CRAN's bslib cannot show it.
library(BrassDB)
args <- commandArgs(trailingOnly = TRUE)
version <- if (length(args)) args[1] else readLines("VERSION")[1]
local <- if (length(args) > 1) args[-1] else brass_pack_local_packages(c(Sys.glob("../BrassDB_*.tar.gz"), Sys.glob("../bslib_*.tar.gz")))
if (!any(grepl("^BrassDB_", basename(local)))) stop("Give the BrassDB tarball: Rscript deploy/pack.R ", version, " path/to/BrassDB_x.y.z.tar.gz")
if (file.exists("precompile.R") && !length(list.files("bslib-precompiled"))) stop("Run `Rscript precompile.R` first: the pack ships the compiled stylesheet.")
pack <- brass_pack(".", app = "{{name}}", version = version, out_dir = "..",
                   processes = {{processes}}, worker = "worker.R", local_packages = local,{{clinic_env}}
                   packages = c("shiny", "bslib", "brand.yml", "BrassDB", "duckdb", "writexl"))
message("Pack ready: ", pack)
