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
local <- if (length(args) > 1) args[-1] else brass_pack_local_packages(c(Sys.glob("../BrassDB_*.tar.gz"), Sys.glob("../bslib_*.tar.gz"),
                                                                         Sys.glob("../BrassDB.enterprise_*.tar.gz")))
if (!any(grepl("^BrassDB_", basename(local)))) stop("Give the BrassDB tarball: Rscript deploy/pack.R ", version, " path/to/BrassDB_x.y.z.tar.gz")
# sign-in and administration (R/access.R): BrassDB.enterprise, its password
# hashing (sodium) and the QR code of the authenticator set-up (qrcode)
enterprise <- grepl("TRUE", grep("^platform_enterprise <- ", readLines("R/access.R"), value = TRUE)[1], fixed = TRUE)
if (enterprise && !any(grepl("^BrassDB\\.enterprise_", basename(local))))
  stop("This platform signs in with BrassDB.enterprise: give its tarball too, or put it in BRASSDB_LOCAL_PACKAGES.")
if (file.exists("precompile.R") && !length(list.files("bslib-precompiled"))) stop("Run `Rscript precompile.R` first: the pack ships the compiled stylesheet.")
pack <- brass_pack(".", app = "{{name}}", version = version, out_dir = "..",
                   processes = {{processes}}, worker = "worker.R", local_packages = local,{{clinic_env}}
                   packages = c("shiny", "bslib", "brand.yml", "BrassDB", "duckdb", "writexl",
                                if (enterprise) c("BrassDB.enterprise", "sodium", "qrcode")))
message("Pack ready: ", pack)
