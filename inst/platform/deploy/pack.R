# Build the install pack of {{title}} for a server (needs internet once, for CRAN):
#   Rscript deploy/pack.R <version> [BrassDB tarball and other local package tarballs...]
# Writes ../{{name}}-<version>/ with Docker Compose and systemd targets. Until
# BrassDB is on CRAN, give its tarball, for example ../BrassDB_{{brassdb_version}}.tar.gz.
library(BrassDB)
args <- commandArgs(trailingOnly = TRUE)
version <- if (length(args)) args[1] else readLines("VERSION")[1]
local <- if (length(args) > 1) args[-1] else Sys.glob("../BrassDB_*.tar.gz")
if (!length(local)) stop("Give the BrassDB tarball: Rscript deploy/pack.R ", version, " path/to/BrassDB_x.y.z.tar.gz")
pack <- brass_pack(".", app = "{{name}}", version = version, out_dir = "..",
                   processes = {{processes}}, worker = "worker.R", local_packages = local,{{clinic_env}}
                   packages = c("shiny", "bslib", "BrassDB", "duckdb", "writexl"))
message("Pack ready: ", pack)
